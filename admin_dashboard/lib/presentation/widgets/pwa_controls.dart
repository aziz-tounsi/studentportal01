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

class PwaSettingsCard extends ConsumerWidget {
  @visibleForTesting
  final bool forceWebUi;
  const PwaSettingsCard({super.key, this.forceWebUi = false});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pwa = ref.watch(pwaManagerProvider);
    final versionLabel = pwa.currentVersion ?? '1.0.0+1';

    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE2E8F0)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.02),
            blurRadius: 6,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 14),
            child: Row(
              children: [
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Application & Mises à jour',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF1E293B),
                        ),
                      ),
                      SizedBox(height: 2),
                      Text(
                        'Version de l\'application et déploiement instantané',
                        style: TextStyle(
                          fontSize: 12,
                          color: Color(0xFF64748B),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const Divider(height: 1, color: Color(0xFFE2E8F0)),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
            child: Row(
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: pwa.updateAvailable
                        ? const Color(0xFFEEF2FF)
                        : const Color(0xFFF1F5F9),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(
                    pwa.updateAvailable
                        ? Icons.system_update_alt_rounded
                        : Icons.verified_outlined,
                    color: pwa.updateAvailable
                        ? const Color(0xFF6D4CF6)
                        : const Color(0xFF64748B),
                    size: 19,
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        pwa.updateAvailable
                            ? 'Mise à jour prête (${pwa.latestVersion ?? ''})'
                            : 'Version installée : $versionLabel',
                        style: const TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFF1E293B),
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        pwa.updateAvailable
                            ? 'Cliquez pour appliquer la nouvelle version sans réinstaller'
                            : (kIsWeb || forceWebUi
                                ? 'Vérifiez si une mise à jour est disponible sur le serveur'
                                : 'Mode natif local'),
                        style: const TextStyle(
                          fontSize: 12,
                          color: Color(0xFF64748B),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                if (pwa.updateAvailable) ...[
                  SizedBox(
                    height: 36,
                    child: ElevatedButton.icon(
                      onPressed: () =>
                          ref.read(pwaManagerProvider.notifier).applyUpdateNow(),
                      icon: const Icon(Icons.refresh_rounded, size: 15),
                      label: const Text(
                        'Mettre à jour',
                        style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                      ),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF6D4CF6),
                        foregroundColor: Colors.white,
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                    ),
                  ),
                ] else ...[
                  SizedBox(
                    height: 36,
                    child: OutlinedButton(
                      onPressed: pwa.isChecking
                          ? null
                          : () async {
                              final notifier =
                                  ref.read(pwaManagerProvider.notifier);
                              final hasUpdate = await notifier.checkForUpdates();
                              if (!context.mounted) return;
                              if (hasUpdate) {
                                await notifier.applyUpdateNow();
                              } else {
                                ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                                  SnackBar(
                                    content: Text(
                                      'Application à jour ($versionLabel).',
                                    ),
                                    backgroundColor: const Color(0xFF059669),
                                  ),
                                );
                              }
                            },
                      style: OutlinedButton.styleFrom(
                        foregroundColor: const Color(0xFF1E293B),
                        side: const BorderSide(color: Color(0xFFE2E8F0)),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                      child: pwa.isChecking
                          ? const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Text(
                              'Vérifier les mises à jour',
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (pwa.canInstall && (kIsWeb || forceWebUi)) ...[
            const Divider(height: 1, color: Color(0xFFE2E8F0)),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
              child: Row(
                children: [
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      color: const Color(0xFFEFF6FF),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(
                      Icons.install_desktop_rounded,
                      color: Color(0xFF2563EB),
                      size: 19,
                    ),
                  ),
                  const SizedBox(width: 14),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Installer sur ce PC',
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFF1E293B),
                          ),
                        ),
                        SizedBox(height: 2),
                        Text(
                          'Ajoute l\'application sur le Bureau et dans le Menu Démarrer',
                          style: TextStyle(
                            fontSize: 12,
                            color: Color(0xFF64748B),
                          ),
                        ),
                      ],
                    ),
                  ),
                  SizedBox(
                    height: 36,
                    child: OutlinedButton.icon(
                      onPressed: () async {
                        final outcome =
                            await ref.read(pwaManagerProvider.notifier).installOnPc();
                        if (!context.mounted) return;
                        if (outcome == 'accepted') {
                          ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                            const SnackBar(
                              content: Text('Application installée sur votre PC !'),
                              backgroundColor: Color(0xFF059669),
                            ),
                          );
                        }
                      },
                      icon: const Icon(Icons.download_rounded, size: 15),
                      label: const Text(
                        'Installer sur PC',
                        style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                      ),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: const Color(0xFF2563EB),
                        side: const BorderSide(color: Color(0xFFBFDBFE)),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}
