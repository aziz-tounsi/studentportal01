import { serve } from "https://deno.land/std@0.168.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2.39.8";
import { corsHeaders } from "../_shared/cors.ts";

interface LoginRequest {
  identifier?: string;
  password?: string;
  selected_user_id?: string;
}

interface CandidateRow {
  id: string;
  school_id: string;
  email: string;
  full_name: string;
  phone: string | null;
  student_code: string | null;
  niveau_code: string | null;
}

function jsonResp(body: Record<string, unknown>, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

async function verifyPasswordWithGoTrue(
  supabaseUrl: string,
  anonKey: string,
  email: string,
  password: string,
): Promise<Record<string, unknown> | null> {
  const resp = await fetch(`${supabaseUrl}/auth/v1/token?grant_type=password`, {
    method: "POST",
    headers: {
      apikey: anonKey,
      "Content-Type": "application/json",
    },
    body: JSON.stringify({ email, password }),
  });

  if (!resp.ok) {
    return null;
  }

  const data = await resp.json();
  if (!data || typeof data.access_token !== "string" || typeof data.refresh_token !== "string") {
    return null;
  }
  return data as Record<string, unknown>;
}

serve(async (req: Request) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }

  if (req.method !== "POST") {
    return jsonResp({ error: "Method not allowed" }, 405);
  }

  try {
    const supabaseUrl = Deno.env.get("SUPABASE_URL") ?? "";
    const supabaseAnonKey = Deno.env.get("SUPABASE_ANON_KEY") ?? "";
    const supabaseServiceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";

    if (!supabaseUrl || !supabaseAnonKey || !supabaseServiceRoleKey) {
      return jsonResp({ error: "Missing server configuration" }, 500);
    }

    const body = (await req.json()) as LoginRequest;
    const identifier = (body.identifier ?? "").trim();
    const password = body.password ?? "";
    const selectedUserId = (body.selected_user_id ?? "").trim();

    if (!identifier || !password) {
      return jsonResp({ error: "Identifier and password are required" }, 400);
    }

    // Standard email login fast-path
    if (identifier.includes("@") && !selectedUserId) {
      const authData = await verifyPasswordWithGoTrue(
        supabaseUrl,
        supabaseAnonKey,
        identifier.toLowerCase(),
        password,
      );
      if (!authData) {
        return jsonResp({ error: "Invalid login credentials" }, 401);
      }
      return jsonResp({
        multiple_accounts: false,
        email: identifier.toLowerCase(),
        session: authData,
      });
    }

    // Phone / student_code candidate lookup via service_role RPC
    const adminClient = createClient(supabaseUrl, supabaseServiceRoleKey, {
      auth: { autoRefreshToken: false, persistSession: false },
    });

    const { data: candidatesRaw, error: lookupError } = await adminClient.rpc(
      "find_student_login_candidates",
      { p_identifier: identifier },
    );

    if (lookupError) {
      return jsonResp({ error: "Login lookup failed" }, 500);
    }

    let candidates = (Array.isArray(candidatesRaw) ? candidatesRaw : []) as CandidateRow[];
    if (selectedUserId) {
      candidates = candidates.filter((c) => c.id === selectedUserId);
    }

    if (candidates.length === 0) {
      return jsonResp({ error: "Invalid login credentials" }, 401);
    }

    // Verify password against GoTrue for each matching candidate (capped for safety)
    const verified: Array<{ candidate: CandidateRow; authData: Record<string, unknown> }> = [];
    for (const candidate of candidates.slice(0, 10)) {
      const authData = await verifyPasswordWithGoTrue(
        supabaseUrl,
        supabaseAnonKey,
        candidate.email,
        password,
      );
      if (authData) {
        verified.push({ candidate, authData });
      }
    }

    if (verified.length === 0) {
      return jsonResp({ error: "Invalid login credentials" }, 401);
    }

    if (verified.length === 1) {
      return jsonResp({
        multiple_accounts: false,
        email: verified[0].candidate.email,
        session: verified[0].authData,
      });
    }

    // Multiple siblings share the same phone & password: prompt profile selection
    return jsonResp({
      multiple_accounts: true,
      accounts: verified.map((v) => ({
        id: v.candidate.id,
        full_name: v.candidate.full_name,
        niveau_code: v.candidate.niveau_code,
        student_code: v.candidate.student_code,
      })),
    });
  } catch (err) {
    return jsonResp(
      { error: err instanceof Error ? err.message : "Unexpected error" },
      500,
    );
  }
});
