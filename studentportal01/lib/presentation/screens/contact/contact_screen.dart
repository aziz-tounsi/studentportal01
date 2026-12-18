import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/l10n/app_localizations.dart';
import '../../../core/services/connectivity_service.dart';
import '../../../core/theme/arabic_typography.dart';
import '../../../core/theme/responsive.dart';
import '../../../data/services/offline_cache_service.dart';
import '../../providers/auth_provider.dart';
import '../../providers/nav_bar_provider.dart';
import '../../providers/school_provider.dart';
import '../../widgets/contact_skeleton.dart';
import '../../widgets/bouncing_wrapper.dart';
import '../../widgets/ios_edge_swipe_back.dart';

String _firstNonEmpty(List<dynamic> candidates, {String fallback = ''}) {
  for (final c in candidates) {
    final s = c?.toString().trim() ?? '';
    if (s.isNotEmpty) return s;
  }
  return fallback;
}

const Map<String, dynamic> _defaultContactScheduleDays = {
  'lun': {'label': 'Lun', 'fullName': 'Lundi', 'open': '08h00', 'close': '17h00', 'isClosed': false},
  'mar': {'label': 'Mar', 'fullName': 'Mardi', 'open': '08h00', 'close': '17h00', 'isClosed': false},
  'mer': {'label': 'Mer', 'fullName': 'Mercredi', 'open': '08h00', 'close': '17h00', 'isClosed': false},
  'jeu': {'label': 'Jeu', 'fullName': 'Jeudi', 'open': '08h00', 'close': '17h00', 'isClosed': false},
  'ven': {'label': 'Ven', 'fullName': 'Vendredi', 'open': '08h00', 'close': '17h00', 'isClosed': false},
  'sam': {'label': 'Sam', 'fullName': 'Samedi', 'open': '08h00', 'close': '17h00', 'isClosed': false},
  'dim': {'label': 'Dim', 'fullName': 'Dimanche', 'open': '08h00', 'close': '17h00', 'isClosed': true},
};

Map<String, dynamic> _buildContactPayload({
  required Map<String, dynamic> settings,
  required dynamic school,
}) {
  return {
    'phone': _firstNonEmpty([settings['phone'], school?.phone]),
    'email': _firstNonEmpty([settings['email'], school?.email]),
    'address': _firstNonEmpty([settings['address'], school?.address]),
    'facebook': _firstNonEmpty([settings['facebook']]),
    'instagram': _firstNonEmpty([settings['instagram']]),
    'tiktok': _firstNonEmpty([settings['tiktok']]),
    'maps': _firstNonEmpty([settings['maps']]),
    'website': _firstNonEmpty([settings['website']]),
    'school_name': school?.name ?? '',
    'show_phone': settings['show_phone'] ?? true,
    'show_email': settings['show_email'] ?? true,
    'show_address': settings['show_address'] ?? true,
    'show_website': settings['show_website'] ?? true,
    'show_facebook': settings['show_facebook'] ?? true,
    'show_instagram': settings['show_instagram'] ?? true,
    'show_tiktok': settings['show_tiktok'] ?? true,
    'show_maps': settings['show_maps'] ?? true,
    'hours': settings['hours'] ?? 'Lun - Sam: 08:00 - 17:00',
    'schedule_badge': settings['schedule_badge'] ?? 'Ouvert',
    'schedule_description': settings['schedule_description'] ?? '',
    'schedule_days': settings['schedule_days'] ?? _defaultContactScheduleDays,
  };
}

// Provider to fetch live contact info strictly for the active student's school with offline cache
final contactInfoProvider = FutureProvider<Map<String, dynamic>>((ref) async {
  final authSlice = ref.watch(
    authProvider.select(
      (s) => (userId: s.user?.id, schoolId: s.user?.schoolId ?? ''),
    ),
  );
  final school = await ref.watch(schoolProvider.future);
  final schoolId = (school?.id ?? '').isNotEmpty ? school!.id : authSlice.schoolId;
  final cacheKey = schoolId.isNotEmpty ? 'contact_info_$schoolId' : null;

  Map<String, dynamic>? readCachedContact() {
    if (cacheKey == null) return null;
    final cached = OfflineCacheService.instance.getMap(cacheKey);
    if (cached == null || cached.isEmpty) return null;
    return cached;
  }

  if (ConnectivityService.instance.isOffline) {
    final cached = readCachedContact();
    if (cached != null) return cached;
  }

  Map<String, dynamic> settings = {};
  if (schoolId.isNotEmpty && !ConnectivityService.instance.isOffline) {
    try {
      final supabase = Supabase.instance.client;
      final response = await supabase
          .from('app_settings')
          .select()
          .eq('key', 'contact_info')
          .eq('school_id', schoolId)
          .maybeSingle()
          .timeout(const Duration(seconds: 5));

      if (response != null && response['value'] != null) {
        settings = Map<String, dynamic>.from(response['value'] as Map);
        final payload = _buildContactPayload(settings: settings, school: school);
        await OfflineCacheService.instance.setJson(
          cacheKey!,
          payload,
          userId: authSlice.userId,
          schoolId: schoolId,
        );
        ConnectivityService.instance.reportNetworkSuccess();
        return payload;
      }
    } catch (e) {
      ConnectivityService.instance.reportNetworkError(e);
      debugPrint('Note fetching scoped contact settings: $e');
      final cached = readCachedContact();
      if (cached != null) return cached;
    }
  }

  final fallback = readCachedContact();
  if (fallback != null && settings.isEmpty) return fallback;

  final payload = _buildContactPayload(settings: settings, school: school);
  if (cacheKey != null) {
    await OfflineCacheService.instance.setJson(
      cacheKey,
      payload,
      userId: authSlice.userId,
      schoolId: schoolId,
    );
  }
  return payload;
});

class ContactScreen extends ConsumerWidget {
  const ContactScreen({super.key});

  Future<void> _launchUrl(String url) async {
    var trimmed = url.trim();
    if (trimmed.isEmpty) return;
    if (!trimmed.startsWith('http://') &&
        !trimmed.startsWith('https://') &&
        !trimmed.startsWith('mailto:') &&
        !trimmed.startsWith('tel:')) {
      trimmed = 'https://$trimmed';
    }
    final uri = Uri.tryParse(trimmed);
    if (uri == null) return;
    try {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (e) {
      debugPrint('Error launching url: $e');
    }
  }

  Future<void> _launchPhone(String phone) async {
    final clean = phone.replaceAll(' ', '').trim();
    if (clean.isEmpty) return;
    final uri = Uri(scheme: 'tel', path: clean);
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri);
    }
  }

  Future<void> _launchEmail(String email) async {
    final cleanEmail = email.trim();
    if (cleanEmail.isEmpty) return;
    final uri = Uri(scheme: 'mailto', path: cleanEmail);
    try {
      final launched = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!launched) {
        await launchUrl(uri);
      }
    } catch (e) {
      debugPrint('Error launching email: $e');
      try {
        await launchUrl(uri);
      } catch (err) {
        debugPrint('Fallback error launching email: $err');
      }
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final contactInfoAsync = ref.watch(contactInfoProvider);

    return Scaffold(
      backgroundColor: const Color(0xFFF8F0FC),
      extendBody: true,
      body: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Color(0xFFF8F0FC),
              Color(0xFFF0E6F8),
              Color(0xFFEAF0FA),
              Color(0xFFF4F8FC),
              Color(0xFFFAFCFD),
            ],
            stops: [0.0, 0.25, 0.5, 0.75, 1.0],
          ),
        ),
        child: SafeArea(
          bottom: false,
          child: contactInfoAsync.when(
            skipLoadingOnReload: true,
            skipLoadingOnRefresh: true,
            data: (contactInfo) => RefreshIndicator(
              onRefresh: () {
                ref.invalidate(schoolProvider);
                return ref.refresh(contactInfoProvider.future);
              },
              color: const Color(0xFFFF2D78),
              child: Align(
                alignment: Alignment.topCenter,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 640),
                  child: CustomScrollView(
                    physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
                    slivers: [
                    // Custom App Bar with Circular Return Button
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(context.horizontalPadding, 16, context.horizontalPadding, 12),
                        child: Builder(
                          builder: (ctx) {
                            final isRtl = Directionality.of(ctx) == TextDirection.rtl;
                            return Row(
                              children: [
                                BouncingWrapper(
                                  shrinkScale: 0.86,
                                  overshootScale: 1.10,
                                  delayNavigation: false,
                                  hitPadding: const EdgeInsets.symmetric(vertical: 8),
                                  onTap: () {
                                    final swipeBack = IosEdgeSwipeBack.of(context);
                                    if (swipeBack != null) {
                                      swipeBack.animateBack();
                                    } else {
                                      final fromAIChat = ref.read(navigatedFromAIChatProvider);
                                      if (fromAIChat) {
                                        ref.read(navigatedFromAIChatProvider.notifier).state = false;
                                        context.go('/ai-chat');
                                      } else {
                                        ref.read(sideDrawerOpenProvider.notifier).state = true;
                                        context.go('/');
                                      }
                                    }
                                  },
                                  child: Container(
                                    width: context.scaleW(44).clamp(38.0, 48.0),
                                    height: context.scaleW(44).clamp(38.0, 48.0),
                                    decoration: BoxDecoration(
                                      color: Colors.white,
                                      shape: BoxShape.circle,
                                      boxShadow: [
                                        BoxShadow(
                                          color: Colors.black.withValues(alpha: 0.06),
                                          blurRadius: 12,
                                          offset: const Offset(0, 3),
                                        ),
                                      ],
                                    ),
                                    child: Center(
                                      child: Directionality(
                                        textDirection: TextDirection.ltr,
                                        child: Icon(
                                          isRtl ? Icons.arrow_forward_ios_rounded : Icons.arrow_back_ios_new_rounded,
                                          size: context.scaleW(18).clamp(16.0, 20.0),
                                          color: const Color(0xFF1F2937),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                                SizedBox(width: context.scaleW(14).clamp(10.0, 16.0)),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      FittedBox(
                                        fit: BoxFit.scaleDown,
                                        alignment: AlignmentDirectional.centerStart,
                                        child: Text(
                                          l10n.contact,
                                          style: ArabicTypography.headerStyle(
                                            ctx,
                                            fontSize: context.sp(26),
                                            fontWeight: FontWeight.w900,
                                            letterSpacing: -0.6,
                                            color: const Color(0xFF1F2937),
                                          ),
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        l10n.contactSubtitle,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: ArabicTypography.subtitleStyle(
                                          ctx,
                                          fontSize: context.sp(13.5),
                                          fontWeight: FontWeight.w600,
                                          color: Colors.grey.shade600,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            );
                          },
                        ),
                      ),
                    ),
                    
                    // Content
                    SliverPadding(
                      padding: EdgeInsets.fromLTRB(context.horizontalPadding, 8, context.horizontalPadding, 124 + MediaQuery.of(context).padding.bottom),
                      sliver: SliverList(
                        delegate: SliverChildListDelegate([
                          // 1. Header Card - Solid Light White & Borderless
                          Container(
                            padding: EdgeInsets.symmetric(
                              horizontal: AppResponsive.cardPadding(context, base: 24.0),
                              vertical: 28,
                            ),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(26),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.05),
                              blurRadius: 24,
                              offset: const Offset(0, 8),
                            ),
                          ],
                        ),
                        child: Column(
                          children: [
                            Container(
                              padding: const EdgeInsets.all(16),
                              decoration: BoxDecoration(
                                color: const Color(0xFF3B82F6).withValues(alpha: 0.1),
                                borderRadius: BorderRadius.circular(20),
                              ),
                              child: const Icon(
                                Icons.support_agent_rounded,
                                color: Color(0xFF3B82F6),
                                size: 48,
                              ),
                            ),
                            const SizedBox(height: 18),
                            Text(
                              l10n.needHelp,
                              style: ArabicTypography.headerStyle(
                                context,
                                color: const Color(0xFF1F2937),
                                fontSize: 24,
                                fontWeight: FontWeight.w800,
                                letterSpacing: -0.5,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              l10n.contactDesc,
                              textAlign: TextAlign.center,
                              style: ArabicTypography.bodyStyle(
                                context,
                                color: Colors.grey[600],
                                fontSize: 14.5,
                                height: 1.45,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 20),
                      
                      // 2. Single Unified Contact Card (Appelez-nous, Email, Site Web, Visitez-nous all in one)
                      if (contactInfo['show_phone'] != false ||
                          contactInfo['show_email'] != false ||
                          contactInfo['show_website'] != false ||
                          contactInfo['show_address'] != false) ...[
                        _UnifiedContactCard(
                          phone: contactInfo['phone'] ?? '',
                          email: contactInfo['email'] ?? '',
                          website: contactInfo['website'] ?? '',
                          address: contactInfo['address'] ?? '',
                          showPhone: contactInfo['show_phone'] != false,
                          showEmail: contactInfo['show_email'] != false,
                          showWebsite: contactInfo['show_website'] != false,
                          showAddress: contactInfo['show_address'] != false,
                          onCall: () => _launchPhone(contactInfo['phone'] ?? ''),
                          onEmail: () => _launchEmail(contactInfo['email'] ?? ''),
                          onWebsite: () => _launchUrl(contactInfo['website'] ?? ''),
                          onAddress: () {
                            final mapsUrl = (contactInfo['maps'] ?? '').toString().trim();
                            if (mapsUrl.isNotEmpty) {
                              _launchUrl(mapsUrl);
                              return;
                            }
                            final addr = (contactInfo['address'] ?? '').toString().trim();
                            if (addr.isNotEmpty) {
                              _launchUrl('https://www.google.com/maps/search/?api=1&query=${Uri.encodeComponent(addr)}');
                            }
                          },
                        ),
                        const SizedBox(height: 20),
                      ],

                      // 3. Dedicated Opening Hours Table (Horaires Card - Clean, no description, no row arrow)
                      _OpeningHoursCard(contactInfo: contactInfo),
                      const SizedBox(height: 20),

                      // 4. Clickable iOS-Style Location Map Preview Card (Under Horaires -> Opens Real Google Maps Location)
                      if (contactInfo['show_maps'] != false) ...[
                        _IosStyleMapPreviewCard(
                          address: _firstNonEmpty(
                            [contactInfo['address'], contactInfo['school_name']],
                            fallback: l10n.etablissement,
                          ),
                          onTap: () {
                            final mapsUrl = (contactInfo['maps'] ?? '').toString().trim();
                            if (mapsUrl.isNotEmpty) {
                              _launchUrl(mapsUrl);
                              return;
                            }
                            final addr = _firstNonEmpty([
                              contactInfo['address'],
                              contactInfo['school_name'],
                            ]);
                            if (addr.isNotEmpty) {
                              _launchUrl('https://www.google.com/maps/search/?api=1&query=${Uri.encodeComponent(addr)}');
                            }
                          },
                        ),
                        const SizedBox(height: 28),
                      ] else
                        const SizedBox(height: 8),
                      
                      // 5. Social Media Section with Instagram & TikTok PNG Icons
                      Builder(
                        builder: (context) {
                          final socialButtons = <Widget>[
                            if (contactInfo['show_facebook'] != false)
                              _SocialButton(
                                iconWidget: const Icon(Icons.facebook, color: Color(0xFF1877F2), size: 38),
                                label: 'Facebook',
                                onTap: () => _launchUrl(contactInfo['facebook'] ?? ''),
                              ),
                            if (contactInfo['show_instagram'] != false)
                              _SocialButton(
                                iconWidget: Image.asset(
                                  'assets/icons/insta.png',
                                  width: 50,
                                  height: 50,
                                  fit: BoxFit.contain,
                                  errorBuilder: (context, error, stackTrace) =>
                                      const Icon(Icons.camera_alt_rounded, color: Color(0xFFE1306C), size: 35),
                                ),
                                label: 'Instagram',
                                onTap: () => _launchUrl(contactInfo['instagram'] ?? ''),
                              ),
                            if (contactInfo['show_tiktok'] != false)
                              _SocialButton(
                                iconWidget: Image.asset(
                                  'assets/icons/tiktok.png',
                                  width: 32,
                                  height: 32,
                                  fit: BoxFit.contain,
                                  errorBuilder: (context, error, stackTrace) =>
                                      const Icon(Icons.music_note_rounded, color: Colors.black, size: 32),
                                ),
                                label: 'TikTok',
                                onTap: () => _launchUrl(contactInfo['tiktok'] ?? ''),
                              ),
                          ];
                          if (socialButtons.isEmpty) {
                            return const SizedBox.shrink();
                          }
                          final spacedButtons = <Widget>[];
                          for (var i = 0; i < socialButtons.length; i++) {
                            if (i > 0) spacedButtons.add(const SizedBox(width: 20));
                            spacedButtons.add(socialButtons[i]);
                          }
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 4),
                                child: Text(
                                  l10n.joinUsSocial,
                                  style: ArabicTypography.subtitleStyle(
                                    context,
                                    fontSize: 17,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: -0.3,
                                    color: const Color(0xFF1F2937),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 14),
                              Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: spacedButtons,
                              ),
                            ],
                          );
                        },
                      ),
                    ]),
                  ),
                ),
              ],
            ),
          ),
        ),
            ),
            loading: () => const ContactSkeleton(),
            error: (context, error) => const Center(child: Text('Erreur de chargement')),
          ),
        ),
      ),
    );
  }
}

// Unified Contact Card: Appelez-nous, Email, Site Web, and Visitez-nous combined in one white card
class _UnifiedContactCard extends StatelessWidget {
  final String phone;
  final String email;
  final String website;
  final String address;
  final bool showPhone;
  final bool showEmail;
  final bool showWebsite;
  final bool showAddress;
  final VoidCallback onCall;
  final VoidCallback onEmail;
  final VoidCallback onWebsite;
  final VoidCallback onAddress;

  const _UnifiedContactCard({
    required this.phone,
    required this.email,
    required this.website,
    required this.address,
    this.showPhone = true,
    this.showEmail = true,
    this.showWebsite = true,
    this.showAddress = true,
    required this.onCall,
    required this.onEmail,
    required this.onWebsite,
    required this.onAddress,
  });

  String _getShortUrl(String url) {
    try {
      final uri = Uri.parse(url);
      return uri.host.replaceFirst('www.', '');
    } catch (_) {
      return url;
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final rows = <Widget>[
      if (showPhone)
        _ContactRow(
          icon: Icons.phone_rounded,
          iconColor: const Color(0xFF10B981),
          label: l10n.callUs,
          value: '\u200E$phone',
          onTap: onCall,
        ),
      if (showEmail)
        _ContactRow(
          icon: Icons.email_rounded,
          iconColor: const Color(0xFF3B82F6),
          label: l10n.email,
          value: email,
          onTap: onEmail,
        ),
      if (showWebsite)
        _ContactRow(
          icon: Icons.language_rounded,
          iconColor: const Color(0xFF8B5CF6),
          label: l10n.website,
          value: _getShortUrl(website),
          onTap: onWebsite,
        ),
      if (showAddress)
        _ContactRow(
          icon: Icons.location_on_rounded,
          iconColor: const Color(0xFFEF4444),
          label: l10n.visitUs,
          value: address,
          onTap: onAddress,
        ),
    ];

    if (rows.isEmpty) return const SizedBox.shrink();

    final spacedChildren = <Widget>[];
    for (var i = 0; i < rows.length; i++) {
      if (i > 0) {
        spacedChildren.add(const Divider(color: Color(0xFFF1F5F9), height: 22));
      }
      spacedChildren.add(rows[i]);
    }

    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: AppResponsive.cardPadding(context, base: 20.0),
        vertical: 22,
      ),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(26),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.05),
            blurRadius: 24,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header left: Section Title WITHOUT icon
          Text(
            l10n.nosCoordonnees,
            style: ArabicTypography.subtitleStyle(
              context,
              fontSize: 18,
              fontWeight: FontWeight.w700,
              color: const Color(0xFF0F172A),
              letterSpacing: -0.3,
            ),
          ),
          const SizedBox(height: 16),
          ...spacedChildren,
        ],
      ),
    );
  }
}

class _ContactRow extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final String label;
  final String value;
  final VoidCallback onTap;

  const _ContactRow({
    required this.icon,
    required this.iconColor,
    required this.label,
    required this.value,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final isAr = ArabicTypography.isArabic(context);
    return BouncingWrapper(
      shrinkScale: 0.96,
      overshootScale: 1.02,
      delayNavigation: true,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: iconColor.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(icon, color: iconColor, size: 22),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: ArabicTypography.bodyStyle(
                      context,
                      fontSize: 12,
                      fontWeight: FontWeight.w400,
                      color: const Color(0xFF64748B),
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    value,
                    style: ArabicTypography.bodyStyle(
                      context,
                      fontSize: 14.5,
                      fontWeight: FontWeight.w700,
                      color: const Color(0xFF1E293B),
                    ),
                  ),
                ],
              ),
            ),
            Container(
              padding: const EdgeInsets.all(7),
              decoration: const BoxDecoration(
                color: Color(0xFFF8FAFC),
                shape: BoxShape.circle,
              ),
              child: Directionality(
                textDirection: TextDirection.ltr,
                child: Icon(
                  isAr ? Icons.arrow_back_ios_new_rounded : Icons.arrow_forward_ios_rounded,
                  size: 13,
                  color: const Color(0xFF94A3B8),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// Dedicated Opening Hours Table (Horaires Card) - Clean, no description, no row arrow
class _OpeningHoursCard extends StatelessWidget {
  final Map<String, dynamic> contactInfo;

  const _OpeningHoursCard({required this.contactInfo});

  String _getDayLabel(String key, AppLocalizations l10n) {
    switch (key.toLowerCase()) {
      case 'lun': return l10n.dayLun;
      case 'mar': return l10n.dayMar;
      case 'mer': return l10n.dayMer;
      case 'jeu': return l10n.dayJeu;
      case 'ven': return l10n.dayVen;
      case 'sam': return l10n.daySam;
      case 'dim': return l10n.dayDim;
      default: return key;
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final rawBadge = contactInfo['schedule_badge'] as String?;
    final badge = (rawBadge == null || rawBadge == 'Ouvert à tous')
        ? l10n.openToAll
        : rawBadge;
    final daysConfig = _getDaysConfig();
    final todayWeekday = DateTime.now().weekday; // 1 = Mon, 7 = Sun

    return Container(
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(26),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.05),
            blurRadius: 24,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header row: Title + Badge
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Text(
                l10n.scheduleTitle,
                style: ArabicTypography.subtitleStyle(
                  context,
                  fontSize: 19,
                  fontWeight: FontWeight.w700,
                  color: const Color(0xFF0F172A),
                  letterSpacing: -0.3,
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                decoration: BoxDecoration(
                  color: const Color(0xFFF1F5F9),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 6,
                      height: 6,
                      decoration: const BoxDecoration(
                        shape: BoxShape.circle,
                        color: Color(0xFF0F172A),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      badge,
                      style: ArabicTypography.bodyStyle(
                        context,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: const Color(0xFF0F172A),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          const Divider(color: Color(0xFFF1F5F9), height: 1),
          const SizedBox(height: 4),
          // Days List (No right chevron arrows)
          ...daysConfig.asMap().entries.map((entry) {
            final index = entry.key;
            final item = entry.value;
            final isLast = index == daysConfig.length - 1;
            final isToday = item.weekdayNumber == todayWeekday;

            return Container(
              padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 6),
              decoration: BoxDecoration(
                color: isToday ? const Color(0xFFF8FAFC) : Colors.transparent,
                borderRadius: BorderRadius.circular(10),
                border: isLast
                    ? null
                    : const Border(
                        bottom: BorderSide(color: Color(0xFFF8FAFC), width: 1),
                      ),
              ),
              child: Row(
                children: [
                  SizedBox(
                    width: l10n.locale.languageCode == 'ar' ? 88 : 54,
                    child: Text(
                      _getDayLabel(item.key, l10n),
                      maxLines: 1,
                      softWrap: false,
                      style: ArabicTypography.bodyStyle(
                        context,
                        fontSize: 15,
                        fontWeight: isToday ? FontWeight.w700 : FontWeight.w500,
                        color: isToday ? const Color(0xFF0F172A) : const Color(0xFF475569),
                      ),
                    ),
                  ),
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: isToday ? const Color(0xFF0F172A) : const Color(0xFFCBD5E1),
                    ),
                  ),
                  const SizedBox(width: 20),
                  Expanded(
                    child: Text(
                      item.isClosed ? l10n.closed : '\u200E${item.open} — ${item.close}',
                      style: ArabicTypography.bodyStyle(
                        context,
                        fontSize: 14.5,
                        fontWeight: isToday ? FontWeight.w700 : FontWeight.w500,
                        color: item.isClosed
                            ? const Color(0xFF94A3B8)
                            : (isToday ? const Color(0xFF0F172A) : const Color(0xFF1E293B)),
                      ),
                    ),
                  ),
                ],
              ),
            );
          }),
        ],
      ),
    );
  }

  List<_ScheduleDayDisplay> _getDaysConfig() {
    final rawDays = contactInfo['schedule_days'];
    final defaultDays = [
      _ScheduleDayDisplay(key: 'lun', label: 'Lun', open: '08h00', close: '17h00', isClosed: false, weekdayNumber: 1),
      _ScheduleDayDisplay(key: 'mar', label: 'Mar', open: '08h00', close: '17h00', isClosed: false, weekdayNumber: 2),
      _ScheduleDayDisplay(key: 'mer', label: 'Mer', open: '08h00', close: '17h00', isClosed: false, weekdayNumber: 3),
      _ScheduleDayDisplay(key: 'jeu', label: 'Jeu', open: '08h00', close: '17h00', isClosed: false, weekdayNumber: 4),
      _ScheduleDayDisplay(key: 'ven', label: 'Ven', open: '08h00', close: '17h00', isClosed: false, weekdayNumber: 5),
      _ScheduleDayDisplay(key: 'sam', label: 'Sam', open: '08h00', close: '17h00', isClosed: false, weekdayNumber: 6),
      _ScheduleDayDisplay(key: 'dim', label: 'Dim', open: '08h00', close: '17h00', isClosed: true, weekdayNumber: 7),
    ];

    if (rawDays is Map) {
      final map = Map<String, dynamic>.from(rawDays);
      return defaultDays.map((d) {
        if (map.containsKey(d.key)) {
          final dayData = Map<String, dynamic>.from(map[d.key] as Map);
          final open = dayData['open'] as String? ?? d.open;
          final close = dayData['close'] as String? ?? d.close;
          final isClosed = dayData['isClosed'] as bool? ?? d.isClosed;
          return _ScheduleDayDisplay(
            key: d.key,
            label: d.label,
            open: open,
            close: close,
            isClosed: isClosed,
            weekdayNumber: d.weekdayNumber,
          );
        }
        return d;
      }).toList();
    }

    return defaultDays;
  }
}

class _ScheduleDayDisplay {
  final String key;
  final String label;
  final String open;
  final String close;
  final bool isClosed;
  final int weekdayNumber;

  const _ScheduleDayDisplay({
    required this.key,
    required this.label,
    required this.open,
    required this.close,
    required this.isClosed,
    required this.weekdayNumber,
  });

  String get timeString => isClosed ? 'Fermé' : '$open — $close';
}

// Clickable iOS-Style Location Map Preview Card (Under Horaires -> Opens Real Location)
class _IosStyleMapPreviewCard extends StatelessWidget {
  final String address;
  final VoidCallback onTap;

  const _IosStyleMapPreviewCard({
    required this.address,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return BouncingWrapper(
      shrinkScale: 0.97,
      overshootScale: 1.02,
      delayNavigation: true,
      onTap: onTap,
      child: Container(
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(26),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.05),
              blurRadius: 24,
              offset: const Offset(0, 8),
            ),
          ],
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Stylized iOS Map Viewport
            SizedBox(
              height: 155,
              width: double.infinity,
              child: Stack(
                children: [
                  // Vector Styled Map Canvas
                  CustomPaint(
                    size: const Size(double.infinity, 155),
                    painter: _IosMapCanvasPainter(),
                  ),
                  // Map Pin with Pulse Indicator
                  Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(16),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.15),
                                blurRadius: 10,
                                offset: const Offset(0, 4),
                              ),
                            ],
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.school_rounded, color: Color(0xFFEF4444), size: 14),
                              const SizedBox(width: 4),
                              Text(
                                l10n.etablissement,
                                style: const TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w800,
                                  color: Color(0xFF0F172A),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 2),
                        Container(
                          width: 28,
                          height: 28,
                          decoration: BoxDecoration(
                            color: const Color(0xFFEF4444),
                            shape: BoxShape.circle,
                            border: Border.all(color: Colors.white, width: 3),
                            boxShadow: [
                              BoxShadow(
                                color: const Color(0xFFEF4444).withValues(alpha: 0.4),
                                blurRadius: 12,
                                offset: const Offset(0, 4),
                              ),
                            ],
                          ),
                          child: const Icon(Icons.location_on_rounded, color: Colors.white, size: 16),
                        ),
                      ],
                    ),
                  ),
                  // Google Maps Tag Top Right
                  Positioned(
                    top: 12,
                    right: 12,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.92),
                        borderRadius: BorderRadius.circular(20),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.08),
                            blurRadius: 8,
                          ),
                        ],
                      ),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.map_rounded, size: 12, color: Color(0xFF3B82F6)),
                          SizedBox(width: 4),
                          Text(
                            'Google Maps',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF3B82F6),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
            // Bottom Info Bar
            Padding(
              padding: const EdgeInsets.all(18),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          l10n.locationAccess,
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFF0F172A),
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          address,
                          style: const TextStyle(
                            fontSize: 13,
                            color: Color(0xFF64748B),
                            fontWeight: FontWeight.w500,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  BouncingWrapper(
                    shrinkScale: 0.92,
                    overshootScale: 1.06,
                    delayNavigation: true,
                    onTap: onTap,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(
                          colors: [Color(0xFF3B82F6), Color(0xFF2563EB)],
                        ),
                        borderRadius: BorderRadius.circular(14),
                        boxShadow: [
                          BoxShadow(
                            color: const Color(0xFF3B82F6).withValues(alpha: 0.35),
                            blurRadius: 10,
                            offset: const Offset(0, 4),
                          ),
                        ],
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.directions_rounded, color: Colors.white, size: 16),
                          const SizedBox(width: 6),
                          Text(
                            l10n.directions,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// Stylized iOS Map Canvas Painter
class _IosMapCanvasPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final bgPaint = Paint()..color = const Color(0xFFF4F6F8);
    canvas.drawRect(Rect.fromLTWH(0, 0, size.width, size.height), bgPaint);

    // Park / Green Area
    final greenPaint = Paint()..color = const Color(0xFFE5F4E3);
    final parkPath = Path()
      ..moveTo(0, size.height * 0.4)
      ..cubicTo(size.width * 0.2, size.height * 0.3, size.width * 0.3, size.height * 0.7, size.width * 0.45, size.height * 0.6)
      ..lineTo(size.width * 0.45, size.height)
      ..lineTo(0, size.height)
      ..close();
    canvas.drawPath(parkPath, greenPaint);

    // Water River (Soft Blue)
    final waterPaint = Paint()
      ..color = const Color(0xFFD6EAF8)
      ..strokeWidth = 14
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    final waterPath = Path()
      ..moveTo(size.width * 0.6, 0)
      ..cubicTo(size.width * 0.75, size.height * 0.4, size.width * 0.65, size.height * 0.65, size.width, size.height * 0.9);
    canvas.drawPath(waterPath, waterPaint);

    // Roads Secondary (Soft White)
    final secRoadPaint = Paint()
      ..color = Colors.white
      ..strokeWidth = 8
      ..style = PaintingStyle.stroke;
    
    canvas.drawLine(Offset(0, size.height * 0.25), Offset(size.width, size.height * 0.35), secRoadPaint);
    canvas.drawLine(Offset(size.width * 0.3, 0), Offset(size.width * 0.2, size.height), secRoadPaint);
    canvas.drawLine(Offset(size.width * 0.8, 0), Offset(size.width * 0.75, size.height), secRoadPaint);

    // Main Avenue (Yellow/Orange iOS Highway)
    final mainRoadBorder = Paint()
      ..color = const Color(0xFFFDE68A)
      ..strokeWidth = 12
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    final mainRoadPath = Path()
      ..moveTo(0, size.height * 0.7)
      ..cubicTo(size.width * 0.4, size.height * 0.65, size.width * 0.5, size.height * 0.45, size.width, size.height * 0.3);
    canvas.drawPath(mainRoadPath, mainRoadBorder);

    final mainRoadInner = Paint()
      ..color = const Color(0xFFFEF3C7)
      ..strokeWidth = 8
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    canvas.drawPath(mainRoadPath, mainRoadInner);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _SocialButton extends StatelessWidget {
  final Widget iconWidget;
  final String label;
  final VoidCallback onTap;

  const _SocialButton({
    required this.iconWidget,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return BouncingWrapper(
      shrinkScale: 0.90,
      overshootScale: 1.10,
      delayNavigation: true,
      onTap: onTap,
      child: Column(
        children: [
          Container(
            width: 58,
            height: 58,
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(20),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.05),
                  blurRadius: 14,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: Center(
              child: iconWidget,
            ),
          ),
          const SizedBox(height: 7),
          Text(
            label,
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: Color(0xFF475569),
            ),
          ),
        ],
      ),
    );
  }
}
