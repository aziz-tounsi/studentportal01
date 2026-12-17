import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/services/pwa_manager.dart';

class PwaUpdateBanner extends ConsumerWidget {
  @visibleForTesting
  final bool forceWebUi;
  const PwaUpdateBanner({super.key, this.forceWebUi = false});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pwa = ref.watch(pwaManagerProvider);
    if ((!kIsWeb && !forceWebUi) || !pwa.updateAvailable) {
      return const SizedBox.shrink();
    }

    return Material(
      color: const Color(0xFFF8FAFC),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
        decoration: const BoxDecoration(
          border: Border(
            bottom: BorderSide(color: Color(0xFFE2E8F0)),
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 26,
              height: 26,
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(7),
                border: Border.all(color: const Color(0xFFE2E8F0)),
              ),
              child: const Icon(
                Icons.system_update_alt_rounded,
                size: 14,
                color: Color(0xFF475569),
              ),
            ),
            const SizedBox(width: 10),
            Flexible(
              child: Text.rich(
                TextSpan(
                  children: [
                    const TextSpan(
                      text: 'Nouvelle mise à jour disponible',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF111827),
                      ),
                    ),
                    if (pwa.latestVersion != null &&
                        pwa.latestVersion!.isNotEmpty)
                      TextSpan(
                        text: ' (${pwa.latestVersion})',
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFF475569),
                        ),
                      ),
                    const TextSpan(
                      text: ' — Appliquer sans réinstaller',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w400,
                        color: Color(0xFF64748B),
                      ),
                    ),
                  ],
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: 12),
            FilledButton(
              onPressed: () => ref.read(pwaManagerProvider.notifier).applyUpdateNow(),
              style: const ButtonStyle(
                backgroundColor: WidgetStatePropertyAll(Color(0xFF111827)),
                foregroundColor: WidgetStatePropertyAll(Colors.white),
                overlayColor: WidgetStatePropertyAll(Color(0x14FFFFFF)),
                elevation: WidgetStatePropertyAll(0),
                shadowColor: WidgetStatePropertyAll(Colors.transparent),
                surfaceTintColor: WidgetStatePropertyAll(Colors.transparent),
                padding: WidgetStatePropertyAll(
                  EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                ),
                minimumSize: WidgetStatePropertyAll(Size(0, 30)),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                shape: WidgetStatePropertyAll(
                  RoundedRectangleBorder(
                    borderRadius: BorderRadius.all(Radius.circular(8)),
                  ),
                ),
              ),
              child: const Text(
                'Mettre à jour',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class PwaSidebarActions extends ConsumerWidget {
  @visibleForTesting
  final bool forceWebUi;
  const PwaSidebarActions({super.key, this.forceWebUi = false});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!kIsWeb && !forceWebUi) return const SizedBox.shrink();
    final pwa = ref.watch(pwaManagerProvider);

    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
      child: Column(
        children: [
          if (pwa.canInstall) ...[
            Material(
              color: const Color(0xFF2563EB).withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(12),
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: () async {
                  final outcome = await ref.read(pwaManagerProvider.notifier).installOnPc();
                  if (!context.mounted) return;
                  if (outcome == 'accepted') {
                    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                      const SnackBar(
                        content: Text('Console installée sur votre PC !'),
                        backgroundColor: Color(0xFF059669),
                      ),
                    );
                  }
                },
                child: const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  child: Row(
                    children: [
                      Icon(Icons.install_desktop_rounded, size: 17, color: Color(0xFF60A5FA)),
                      SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'Installer sur PC',
                          style: TextStyle(
                            color: Color(0xFFDBEAFE),
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 6),
          ],
          Material(
            color: Colors.white.withValues(alpha: 0.04),
            borderRadius: BorderRadius.circular(12),
            child: InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: pwa.isChecking
                  ? null
                  : () async {
                      final notifier = ref.read(pwaManagerProvider.notifier);
                      final hasUpdate = await notifier.checkForUpdates();
                      if (!context.mounted) return;
                      if (hasUpdate) {
                        await notifier.applyUpdateNow();
                      } else {
                        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                          SnackBar(
                            content: Text(
                              'Console à jour (${pwa.currentVersion ?? 'v1.0.0'}).',
                            ),
                            backgroundColor: const Color(0xFF0F172A),
                          ),
                        );
                      }
                    },
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                child: Row(
                  children: [
                    Icon(
                      pwa.updateAvailable
                          ? Icons.system_update_alt_rounded
                          : Icons.verified_outlined,
                      size: 16,
                      color: pwa.updateAvailable
                          ? const Color(0xFFA5B4FC)
                          : Colors.white54,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        pwa.updateAvailable
                            ? 'Mise à jour prête'
                            : (pwa.isStandalone
                                ? 'App PC • ${pwa.currentVersion ?? 'v1.0.0'}'
                                : 'Vérifier MAJ (${pwa.currentVersion ?? 'v1.0.0'})'),
                        style: const TextStyle(
                          color: Colors.white60,
                          fontSize: 11.5,
                          fontWeight: FontWeight.w500,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (pwa.isChecking)
                      const SizedBox(
                        width: 12,
                        height: 12,
                        child: CircularProgressIndicator(
                          strokeWidth: 1.5,
                          color: Colors.white54,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
