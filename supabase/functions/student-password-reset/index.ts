import { serve } from "https://deno.land/std@0.168.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2.39.3";
import { corsHeaders } from "../_shared/cors.ts";

const UUID_REGEX =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

function timingSafeEqual(a: string, b: string): boolean {
  if (a.length !== b.length) return false;
  let diff = 0;
  for (let i = 0; i < a.length; i++) {
    diff |= a.charCodeAt(i) ^ b.charCodeAt(i);
  }
  return diff === 0;
}

function jsonResponse(body: Record<string, unknown>, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

async function broadcastSchoolResetEvent(
  supabaseUrl: string,
  serviceRoleKey: string,
  topic: string,
  event: string,
  payload: Record<string, unknown>
): Promise<void> {
  try {
    await fetch(`${supabaseUrl}/realtime/v1/api/broadcast`, {
      method: "POST",
      headers: {
        apikey: serviceRoleKey,
        Authorization: `Bearer ${serviceRoleKey}`,
        "Content-Type": "application/json",
      },
      body: JSON.stringify({
        messages: [{ topic, event, payload }],
      }),
    });
  } catch (err) {
    console.warn("Realtime broadcast warning (non-fatal):", err);
  }
}

serve(async (req: Request) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }

  if (req.method !== "POST") {
    return jsonResponse({ success: false, error: "Method not allowed" }, 405);
  }

  try {
    const supabaseUrl = Deno.env.get("SUPABASE_URL") ?? "";
    const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
    if (!supabaseUrl || !serviceRoleKey) {
      return jsonResponse(
        { success: false, error: "Server configuration missing" },
        500
      );
    }

    const adminClient = createClient(supabaseUrl, serviceRoleKey, {
      auth: { autoRefreshToken: false, persistSession: false },
    });

    const payload = await req.json();
    const action = typeof payload?.action === "string" ? payload.action : "";

    if (action === "create_request") {
      const identifier =
        typeof payload?.identifier === "string"
          ? payload.identifier.trim()
          : typeof payload?.email === "string"
          ? payload.email.trim()
          : "";

      const { data: rpcData, error: rpcError } = await adminClient.rpc(
        "create_password_reset_request",
        { p_email: identifier }
      );

      if (rpcError) {
        return jsonResponse(
          { success: false, error: rpcError.message || "RPC error" },
          500
        );
      }

      if (
        rpcData &&
        typeof rpcData === "object" &&
        rpcData.success === true &&
        rpcData.request_created === true &&
        typeof rpcData.school_id === "string" &&
        rpcData.school_id.length > 0
      ) {
        await broadcastSchoolResetEvent(
          supabaseUrl,
          serviceRoleKey,
          `school_pwd_resets_${rpcData.school_id}`,
          "password_reset_created",
          {
            id: rpcData.request_id,
            school_id: rpcData.school_id,
            email: rpcData.email ?? "",
            full_name: rpcData.full_name ?? rpcData.email ?? "",
            status: "pending",
            requested_at: new Date().toISOString(),
          }
        );
      }

      return jsonResponse(
        (rpcData as Record<string, unknown>) ?? {
          success: true,
          request_created: false,
        }
      );
    }

    if (action !== "complete_reset") {
      return jsonResponse(
        { success: false, error: "Unsupported action" },
        400
      );
    }

    const requestId =
      typeof payload?.request_id === "string" ? payload.request_id.trim() : "";
    const resetToken =
      typeof payload?.reset_token === "string" ? payload.reset_token.trim() : "";
    const newPassword =
      typeof payload?.new_password === "string" ? payload.new_password : "";

    if (!UUID_REGEX.test(requestId) || resetToken.length < 16) {
      return jsonResponse(
        { success: false, error: "Invalid password reset verification token" },
        400
      );
    }

    if (newPassword.length < 8 || newPassword.length > 72 || /\s/.test(newPassword)) {
      return jsonResponse(
        {
          success: false,
          error:
            "Le mot de passe doit contenir entre 8 et 72 caractères sans espaces.",
        },
        400
      );
    }

    const { data: reqRow, error: reqError } = await adminClient
      .from("password_reset_requests")
      .select("id, user_id, school_id, email, status, reset_token, expires_at")
      .eq("id", requestId)
      .maybeSingle();

    if (reqError || !reqRow) {
      return jsonResponse(
        { success: false, error: "Demande de réinitialisation introuvable." },
        404
      );
    }

    const storedToken =
      typeof reqRow.reset_token === "string" ? reqRow.reset_token : "";
    if (!storedToken || !timingSafeEqual(storedToken, resetToken)) {
      return jsonResponse(
        { success: false, error: "Jeton de vérification invalide." },
        403
      );
    }

    if (reqRow.status !== "approved") {
      return jsonResponse(
        {
          success: false,
          error:
            reqRow.status === "completed"
              ? "Ce mot de passe a déjà été réinitialisé."
              : "Cette demande n'est pas approuvée.",
        },
        409
      );
    }

    if (reqRow.expires_at && new Date(reqRow.expires_at) < new Date()) {
      await adminClient
        .from("password_reset_requests")
        .update({
          status: "rejected",
          admin_notes: "Délai d'approbation expiré (72h)",
        })
        .eq("id", reqRow.id)
        .eq("status", "approved");

      return jsonResponse(
        {
          success: false,
          error:
            "Le délai de réinitialisation a expiré. Veuillez soumettre une nouvelle demande.",
        },
        410
      );
    }

    if (!reqRow.user_id) {
      return jsonResponse(
        {
          success: false,
          error: "Aucun compte étudiant n'est lié à cette demande.",
        },
        400
      );
    }

    const { data: userRow, error: userFetchError } = await adminClient
      .from("users")
      .select("id, email, role, school_id")
      .eq("id", reqRow.user_id)
      .maybeSingle();

    if (userFetchError || !userRow) {
      return jsonResponse(
        { success: false, error: "Compte étudiant introuvable." },
        404
      );
    }

    // Security guard: this unauthenticated flow can strictly update student accounts only
    if (userRow.role !== "student") {
      return jsonResponse(
        {
          success: false,
          error:
            "Ce flux de réinitialisation est réservé uniquement aux comptes étudiants.",
        },
        403
      );
    }

    // Atomically claim the approved request before updating password to prevent concurrent replay
    const nowIso = new Date().toISOString();
    const { data: claimedRows, error: claimError } = await adminClient
      .from("password_reset_requests")
      .update({
        status: "completed",
        completed_at: nowIso,
        new_password_sent: true,
        student_notified_at: nowIso,
        admin_notes: "Nouveau mot de passe défini par l'étudiant",
      })
      .eq("id", reqRow.id)
      .eq("status", "approved")
      .select("id");

    if (claimError || !claimedRows || claimedRows.length === 0) {
      return jsonResponse(
        {
          success: false,
          error: "Cette demande a déjà été traitée.",
        },
        409
      );
    }

    const { error: authUpdateError } =
      await adminClient.auth.admin.updateUserById(userRow.id, {
        password: newPassword,
      });

    if (authUpdateError) {
      // Revert claim so the student can retry cleanly
      await adminClient
        .from("password_reset_requests")
        .update({
          status: "approved",
          completed_at: null,
          new_password_sent: false,
        })
        .eq("id", reqRow.id)
        .eq("status", "completed");

      return jsonResponse(
        {
          success: false,
          error:
            authUpdateError.message ||
            "Impossible de mettre à jour le mot de passe Auth.",
        },
        400
      );
    }

    // Keep public.users.initial_password synced so school admins can view the student's current password in Student Profile
    const { error: dbUpdateError } = await adminClient
      .from("users")
      .update({
        initial_password: newPassword,
        force_password_change: false,
        updated_at: nowIso,
      })
      .eq("id", userRow.id);

    if (dbUpdateError) {
      console.error(
        "Failed syncing public.users.initial_password:",
        dbUpdateError
      );
    }

    try {
      await adminClient.from("audit_logs").insert({
        user_id: userRow.id,
        school_id: userRow.school_id,
        action: "student_password_reset_completed",
        entity_type: "password_reset_requests",
        entity_id: reqRow.id,
        metadata: { email: userRow.email },
      });
    } catch (_) {
      // Best-effort audit insert
    }

    if (typeof reqRow.school_id === "string" && reqRow.school_id.length > 0) {
      await broadcastSchoolResetEvent(
        supabaseUrl,
        serviceRoleKey,
        `school_pwd_resets_${reqRow.school_id}`,
        "password_reset_updated",
        {
          id: reqRow.id,
          user_id: userRow.id,
          school_id: reqRow.school_id,
          status: "completed",
        }
      );
    }

    return jsonResponse({
      success: true,
      email: userRow.email,
    });
  } catch (err) {
    console.error("student-password-reset error:", err);
    return jsonResponse(
      {
        success: false,
        error: err instanceof Error ? err.message : "Erreur interne",
      },
      500
    );
  }
});
