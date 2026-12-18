// ignore_for_file: unused_element, unused_field, unused_import

import 'dart:io';
import 'dart:ui';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart' hide TextDirection;
import 'package:file_picker/file_picker.dart';
import '../../widgets/skeleton_network_image.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../../core/l10n/app_localizations.dart';
import '../../../core/theme/arabic_typography.dart';
import '../../../core/theme/responsive.dart';
import '../../providers/suggestions_provider.dart';
import '../../widgets/adaptive_glass.dart';
import '../../widgets/bouncing_wrapper.dart';
import '../../providers/nav_bar_provider.dart';
import '../../widgets/detail_modal_sheet.dart';
import 'write_suggestion_screen.dart';
import '../../widgets/ios_loader.dart';
import '../../widgets/suggestions_screen_skeleton.dart';
import '../../widgets/ios_photo_gallery_viewer.dart';
import '../../widgets/ios_edge_swipe_back.dart';
import '../../widgets/empty_state_glass_card.dart';
import '../../../core/utils/file_download_helper.dart';
import '../../../core/utils/bidi_text_helper.dart';

class SuggestionsScreen extends ConsumerStatefulWidget {
  const SuggestionsScreen({super.key});

  @override
  ConsumerState<SuggestionsScreen> createState() => _SuggestionsScreenState();
}

class _SuggestionsScreenState extends ConsumerState<SuggestionsScreen>
    with SingleTickerProviderStateMixin {
  final TextEditingController _titleController = TextEditingController();
  final TextEditingController _contentController = TextEditingController();
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();

  late AnimationController _searchAnimationController;
  late Animation<double> _searchWidthAnimation;
  bool _isSearching = false;
  String _searchQuery = '';
  final String _selectedFilter = 'all';
  final List<PlatformFile> _attachedFiles = [];
  bool _isSubmitting = false;

  final GlobalKey _emptyBtnKey = GlobalKey();
  final GlobalKey _fabKey = GlobalKey();

  void _openWriteSuggestion(GlobalKey? key) {
    Rect? btnRect;
    if (key != null && key.currentContext != null) {
      final renderBox = key.currentContext?.findRenderObject() as RenderBox?;
      if (renderBox != null && renderBox.hasSize) {
        final origin = renderBox.localToGlobal(Offset.zero);
        btnRect = origin & renderBox.size;
      }
    }
    final screenSize = MediaQuery.sizeOf(context);
    btnRect ??= Rect.fromCenter(
      center: Offset(screenSize.width - 56, screenSize.height - 192),
      width: 64,
      height: 64,
    );

    IosEdgeSwipeBack.cardOriginRect = btnRect;
    IosEdgeSwipeBack.shouldAnimateExpand = true;
    context.go('/write-suggestion');
  }

  @override
  void initState() {
    super.initState();
    _searchAnimationController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 250),
    );
    _searchWidthAnimation = Tween<double>(begin: 0, end: 1).animate(
      CurvedAnimation(
        parent: _searchAnimationController,
        curve: Curves.easeOutCubic,
      ),
    );
  }

  @override
  void dispose() {
    if (_isSearching) {
      ref.read(backSwipeInterceptorProvider.notifier).state = null;
    }
    _titleController.dispose();
    _contentController.dispose();
    _searchController.dispose();
    _searchFocusNode.dispose();
    _searchAnimationController.dispose();
    super.dispose();
  }

  void _toggleSearch() {
    setState(() {
      _isSearching = !_isSearching;
      if (_isSearching) {
        _searchAnimationController.forward();
        ref.read(backSwipeInterceptorProvider.notifier).state = () {
          _toggleSearch();
          return true;
        };
        _searchFocusNode.requestFocus();
      } else {
        ref.read(backSwipeInterceptorProvider.notifier).state = null;
        _searchAnimationController.reverse();
        _searchController.clear();
        _searchQuery = '';
        _searchFocusNode.unfocus();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final suggestionsAsync = ref.watch(suggestionsProvider);
    final optimisticSuggestions = ref.watch(optimisticSuggestionsProvider);
    final isRefreshing = ref.watch(suggestionsRefreshingProvider);

    ref.listen<String?>(suggestionSubmissionErrorProvider, (_, err) {
      if (err != null && mounted) {
        ref.read(suggestionSubmissionErrorProvider.notifier).state = null;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(err), backgroundColor: Colors.red),
        );
      }
    });

    final hasAnySuggestions =
        optimisticSuggestions.isNotEmpty ||
        (suggestionsAsync.valueOrNull?.isNotEmpty ?? false);

    return Stack(
      children: [
        Container(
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
            child: RefreshIndicator(
              color: const Color(0xFFFF2D78),
              backgroundColor: Colors.white,
              onRefresh: () async {
                ref.read(suggestionsRefreshingProvider.notifier).state = true;
                try {
                  // ignore: unused_result
                  await ref.refresh(suggestionsProvider.future);
                } finally {
                  ref.read(suggestionsRefreshingProvider.notifier).state = false;
                }
              },
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onTap: () {
                  if (_isSearching) _toggleSearch();
                },
                onHorizontalDragUpdate: (details) {
                  if (_isSearching) {
                    final isRtl = Directionality.of(context) == TextDirection.rtl;
                    if (isRtl) {
                      if ((details.primaryDelta ?? 0) > 8) _toggleSearch();
                    } else {
                      if ((details.primaryDelta ?? 0) < -8) _toggleSearch();
                    }
                  }
                },
                child: CustomScrollView(
                  physics: const AlwaysScrollableScrollPhysics(
                    parent: BouncingScrollPhysics(),
                  ),
              slivers: [
                // Header with animated search
                SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(
                      AppResponsive.horizontalPadding(context),
                      20,
                      AppResponsive.horizontalPadding(context),
                      20,
                    ),
                    child: _buildAnimatedHeader(l10n),
                  ),
                ),

                // Content
                if (isRefreshing && !suggestionsAsync.hasValue && optimisticSuggestions.isEmpty) ...[
                  const SuggestionsCardsSkeleton(),
                ] else ...[
                suggestionsAsync.when(
                  skipLoadingOnReload: true,
                  skipLoadingOnRefresh: true,
                  data: (fetchedSuggestions) {
                    final fetchedIds = fetchedSuggestions.map((s) => s.id).toSet();
                    final suggestions = [
                      ...optimisticSuggestions.where((s) => !fetchedIds.contains(s.id)),
                      ...fetchedSuggestions,
                    ];

                    // Apply filters and search
                    var filtered = suggestions.where((s) {
                      // Filter by status
                      bool matchesFilter = true;
                      switch (_selectedFilter) {
                        case 'pending':
                          // 'sent' is the DB enum value for pending/unread suggestions
                          matchesFilter =
                              (s.status == 'pending' || s.status == 'sent') &&
                              !s.isRead;
                          break;
                        case 'read':
                          matchesFilter = s.isRead;
                          break;
                        case 'replied':
                          matchesFilter = s.replies.isNotEmpty;
                          break;
                      }

                      // Apply search
                      if (_searchQuery.isNotEmpty) {
                        final typeLabel = _getTypeLabel(
                          s.suggestionType,
                          l10n,
                          s.title,
                        ).toLowerCase();
                        final dateStr = _formatDate(s.createdAt, l10n.locale.languageCode).toLowerCase();
                        return matchesFilter &&
                            (s.title.toLowerCase().contains(_searchQuery) ||
                                s.body.toLowerCase().contains(_searchQuery) ||
                                typeLabel.contains(_searchQuery) ||
                                dateStr.contains(_searchQuery));
                      }

                      return matchesFilter;
                    }).toList();

                    if (suggestions.isEmpty) {
                      return SliverFillRemaining(
                        hasScrollBody: false,
                        child: EmptyStateGlassCard(
                          icon: Icons.lightbulb_rounded,
                          gradientColors: const [Color(0xFF06B6D4), Color(0xFF0284C7)],
                          title: l10n.noSuggestions,
                          subtitle: l10n.suggestionsSubtitle,
                          action: BouncingWrapper(
                            key: _emptyBtnKey,
                            shrinkScale: 0.92,
                            onTap: () => _openWriteSuggestion(_emptyBtnKey),
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
                              decoration: BoxDecoration(
                                gradient: const LinearGradient(
                                  colors: [Color(0xFF06B6D4), Color(0xFF0284C7)],
                                ),
                                borderRadius: BorderRadius.circular(20),
                                boxShadow: [
                                  BoxShadow(
                                    color: const Color(0xFF06B6D4).withValues(alpha: 0.4),
                                    blurRadius: 16,
                                    offset: const Offset(0, 6),
                                  ),
                                ],
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(Icons.add_rounded, color: Colors.white, size: 18),
                                  const SizedBox(width: 6),
                                  Text(
                                    l10n.newSuggestion,
                                    style: const TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w700,
                                      color: Colors.white,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      );
                    }

                    if (filtered.isEmpty) {
                      return SliverFillRemaining(
                        hasScrollBody: false,
                        child: EmptyStateGlassCard(
                          icon: Icons.search_off_rounded,
                          gradientColors: const [Color(0xFF64748B), Color(0xFF475569)],
                          title: l10n.noResults,
                          subtitle: l10n.noSearchResultsDesc,
                        ),
                      );
                    }

                    return SliverPadding(
                      padding: EdgeInsets.fromLTRB(
                        AppResponsive.horizontalPadding(context),
                        0,
                        AppResponsive.horizontalPadding(context),
                        124 + MediaQuery.of(context).padding.bottom,
                      ),
                      sliver: SliverList(
                        delegate: SliverChildListDelegate([
                          ...filtered.map(
                            (suggestion) => _buildSuggestionCard(suggestion, l10n),
                          ),
                        ]),
                      ),
                    );
                  },
                  loading: () {
                    if (optimisticSuggestions.isNotEmpty) {
                      return SliverPadding(
                        padding: EdgeInsets.fromLTRB(
                          AppResponsive.horizontalPadding(context),
                          0,
                          AppResponsive.horizontalPadding(context),
                          124 + MediaQuery.of(context).padding.bottom,
                        ),
                        sliver: SliverList(
                          delegate: SliverChildListDelegate([
                            ...optimisticSuggestions.map(
                              (suggestion) => _buildSuggestionCard(suggestion, l10n),
                            ),
                          ]),
                        ),
                      );
                    }
                    return const SuggestionsCardsSkeleton();
                  },
                  error: (error, stack) => SliverFillRemaining(
                    child: Center(
                      child: Text(
                        'Erreur: $error',
                        style: const TextStyle(color: Colors.white),
                      ),
                    ),
                  ),
                ),
                ],
              ],
            ),
          ),
        ),
      ),
    ),
    // FloatingActionButton positioned manually - only show when there are suggestions
        if (hasAnySuggestions)
          Positioned(
            right: 24,
            bottom: 160,
            child: BouncingWrapper(
              key: _fabKey,
              shrinkScale: 0.88,
              onTap: () => _openWriteSuggestion(_fabKey),
              child: Container(
                  width: 64,
                  height: 64,
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      colors: [Color(0xFF06B6D4), Color(0xFF0284C7)],
                    ),
                    shape: BoxShape.circle,
                    boxShadow: [
                      BoxShadow(
                        color: const Color(0xFF06B6D4).withValues(alpha: 0.45),
                        blurRadius: 24,
                        offset: const Offset(0, 8),
                      ),
                    ],
                  ),
                  child: const Icon(Icons.add, color: Colors.white, size: 28),
                ),
              ),
            ),
      ],
    );
  }

  Widget _buildNewSuggestionCard(BuildContext context, AppLocalizations l10n) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(28),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
        child: Container(
          padding: const EdgeInsets.all(24),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.85),
            borderRadius: BorderRadius.circular(28),
            border: Border.all(
              color: Colors.white.withValues(alpha: 0.5),
              width: 1.5,
            ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.12),
                    blurRadius: 30,
                    offset: const Offset(0, 12),
                  ),
                ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Nouvelle suggestion',
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                  color: Color(0xFF1F2937),
                  letterSpacing: -0.5,
                ),
              ),
              const SizedBox(height: 20),
              DynamicBidiDirectionBuilder(
                controller: _titleController,
                builder: (context, inputDirection) => TextField(
                  controller: _titleController,
                  textDirection: inputDirection,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFF1F2937),
                  ),
                  decoration: InputDecoration(
                    hintText: 'Titre',
                    hintStyle: TextStyle(
                      color: Colors.grey[400],
                      fontWeight: FontWeight.w500,
                    ),
                    filled: true,
                    fillColor: Colors.white,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(16),
                      borderSide: BorderSide.none,
                    ),
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 16,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              DynamicBidiDirectionBuilder(
                controller: _contentController,
                builder: (context, inputDirection) => TextField(
                  controller: _contentController,
                  textDirection: inputDirection,
                  maxLines: 4,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w500,
                    color: Color(0xFF1F2937),
                  ),
                  decoration: InputDecoration(
                    hintText: 'Décrivez votre suggestion...',
                    hintStyle: TextStyle(
                      color: Colors.grey[400],
                      fontWeight: FontWeight.w500,
                    ),
                    filled: true,
                    fillColor: Colors.white,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(16),
                      borderSide: BorderSide.none,
                    ),
                    contentPadding: const EdgeInsets.symmetric(
                    horizontal: 20,
                    vertical: 16,
                  ),
                ),
              ),
              ),
              // File attachments
              if (_attachedFiles.isNotEmpty) ...[
                const SizedBox(height: 12),
                ...List.generate(_attachedFiles.length, (index) {
                  final file = _attachedFiles[index];
                  return Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.attach_file,
                          size: 20,
                          color: Colors.grey[600],
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            file.name,
                            style: const TextStyle(fontSize: 14),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.close, size: 18),
                          onPressed: () {
                            setState(() {
                              _attachedFiles.removeAt(index);
                            });
                          },
                        ),
                      ],
                    ),
                  );
                }),
              ],
              const SizedBox(height: 12),
              // Action buttons
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _pickFiles,
                      icon: const Icon(Icons.attach_file),
                      label: const Text('Joindre'),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: const Color(0xFF8B5CF6),
                        side: const BorderSide(color: Color(0xFF8B5CF6)),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                        ),
                        padding: const EdgeInsets.symmetric(vertical: 14),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    flex: 2,
                    child: ElevatedButton(
                      onPressed: _isSubmitting ? null : _submitSuggestion,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFFFF2D78),
                        foregroundColor: Colors.white,
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                        ),
                        padding: const EdgeInsets.symmetric(vertical: 14),
                      ),
                      child: _isSubmitting
                          ? const IosLoader(size: 20, color: Colors.white)
                          : const Text(
                              'Envoyer',
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 0.3,
                              ),
                            ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSuggestionsListHeader(BuildContext context, int count) {
    final l10n = AppLocalizations.of(context);
    final isAr = l10n.locale.languageCode == 'ar';
    return Row(
      children: [
        Text(
          l10n.mySuggestions,
          style: const TextStyle(
            fontSize: 20,
            fontWeight: FontWeight.w800,
            color: Colors.white,
            letterSpacing: -0.5,
          ),
        ),
        const Spacer(),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.25),
            borderRadius: BorderRadius.circular(16),
          ),
          child: Text(
            isAr ? '$count اقتراح' : '$count suggestion${count > 1 ? 's' : ''}',
            style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: Colors.white,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildSuggestionCard(Suggestion suggestion, AppLocalizations l10n) {
    final color = _getTypeColor(suggestion.suggestionType, suggestion.title, l10n);
    final icon = _getTypeIcon(suggestion.suggestionType, suggestion.title, l10n);
    final typeLabel = _getTypeLabel(suggestion.suggestionType, l10n, suggestion.title);
    final isRepliedUnread = suggestion.replies.isNotEmpty &&
        !ref.watch(readRepliedSuggestionsProvider).contains(suggestion.id);
    final imageAttachments = suggestion.attachments
        .where(_isImageAttachment)
        .toList();
    final hasDocumentAttachment = suggestion.attachments.any(
      (att) => !_isImageAttachment(att),
    );

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: BouncingWrapper(
        shrinkScale: 0.93,
        overshootScale: 1.055,
        delayNavigation: false,
        onTap: () {
          if (suggestion.replies.isNotEmpty || suggestion.isRead) {
            ref.read(readRepliedSuggestionsProvider.notifier).markAsRead(suggestion.id);
          }
          _showSuggestionDetail(suggestion);
        },
        child: ClipRRect(
          borderRadius: BorderRadius.circular(24),
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
            child: Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.85),
                borderRadius: BorderRadius.circular(24),
                border: Border.all(
                  color: Colors.white.withValues(alpha: 0.6),
                  width: 1.5,
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.1),
                    blurRadius: 25,
                    offset: const Offset(0, 10),
                  ),
                ],
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                 Row(
                     crossAxisAlignment: CrossAxisAlignment.start,
                     children: [
                       Container(
                         width: 44,
                         height: 44,
                         decoration: BoxDecoration(
                           gradient: LinearGradient(
                             begin: Alignment.topLeft,
                             end: Alignment.bottomRight,
                             colors: [color, color.withValues(alpha: 0.7)],
                           ),
                           borderRadius: BorderRadius.circular(12),
                           boxShadow: [
                             BoxShadow(
                               color: color.withValues(alpha: 0.3),
                               blurRadius: 8,
                               offset: const Offset(0, 3),
                             ),
                           ],
                         ),
                         child: Icon(icon, color: Colors.white, size: 22),
                       ),
                       const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              // Type label as plain colored text — like announcement cards
                              Text(
                                typeLabel,
                                style: ArabicTypography.subtitleStyle(
                                  context,
                                  text: typeLabel,
                                  fontSize: 13,
                                  fontWeight: isRepliedUnread ? FontWeight.w900 : FontWeight.w700,
                                  color: color,
                                ),
                              ),
                              const SizedBox(height: 3),
                              // Date sent as the prominent info line
                              Text(
                                l10n.formatAnnouncementDateTime(suggestion.createdAt),
                                style: ArabicTypography.bodyStyle(
                                  context,
                                  fontSize: 11.5,
                                  fontWeight: isRepliedUnread ? FontWeight.w800 : FontWeight.w500,
                                  color: isRepliedUnread ? const Color(0xFF1F2937) : Colors.grey[500],
                                  height: 1.2,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ],
                          ),
                        ),
                      ],
                     ),
                    if (suggestion.replies.isNotEmpty || hasDocumentAttachment) ...[
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          if (suggestion.replies.isNotEmpty)
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
                              decoration: BoxDecoration(
                                color: const Color(0xFF10B981).withValues(alpha: 0.14),
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(
                                    Icons.mark_email_read_rounded,
                                    size: 13,
                                    color: Color(0xFF10B981),
                                  ),
                                  const SizedBox(width: 4),
                                  Text(
                                    l10n.locale.languageCode == 'ar'
                                        ? 'تم الرد'
                                        : (l10n.locale.languageCode == 'en' ? 'Replied' : 'Répondu'),
                                    style: const TextStyle(
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w700,
                                      color: Color(0xFF10B981),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          if (hasDocumentAttachment)
                            _buildBadge(
                              l10n.attachment,
                              Colors.purple,
                              Icons.attach_file,
                            ),
                        ],
                      ),
                    ],
                    if (!l10n.isDuplicateSuggestionTypeTitle(
                      suggestion.title,
                      typeLabel,
                    )) ...[
                      const SizedBox(height: 12),
                      Text(
                        suggestion.title,
                        style: ArabicTypography.subtitleStyle(
                          context,
                          text: suggestion.title,
                          fontSize: 15,
                          fontWeight: isRepliedUnread ? FontWeight.w900 : FontWeight.w800,
                          color: isRepliedUnread ? const Color(0xFF111827) : const Color(0xFF1F2937),
                          letterSpacing: -0.3,
                          height: 1.25,
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                    const SizedBox(height: 12),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: _buildHighlightedText(
                            suggestion.body,
                            _searchQuery,
                            ArabicTypography.bodyStyle(
                              context,
                              text: suggestion.body,
                              fontSize: 13,
                              fontWeight: isRepliedUnread ? FontWeight.w700 : FontWeight.w500,
                              color: isRepliedUnread ? const Color(0xFF111827) : Colors.grey[700],
                              height: 1.45,
                            ),
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (imageAttachments.isNotEmpty) ...[
                          const SizedBox(width: 10),
                          _buildImageThumbnail(
                            imageAttachments: imageAttachments,
                            initialIndex: 0,
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 10),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        Icon(
                          Icons.access_time,
                          size: 12,
                          color: isRepliedUnread ? const Color(0xFF1F2937) : Colors.grey[500],
                        ),
                        const SizedBox(width: 4),
                        Text(
                          _getRelativeTime(suggestion.createdAt, l10n.locale.languageCode),
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: isRepliedUnread ? FontWeight.w800 : FontWeight.w600,
                            color: isRepliedUnread ? const Color(0xFF1F2937) : Colors.grey[500],
                          ),
                        ),
                      ],
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  String _getRelativeTime(DateTime date, [String? langCode]) {
    final now = DateTime.now();
    final diff = now.difference(date);
    final lang = langCode ?? 'fr';
    if (diff.inMinutes < 60) {
      if (diff.inMinutes <= 0) {
        if (lang == 'ar') return 'الآن';
        if (lang == 'en') return 'Just now';
        return 'À l\'instant';
      }
      if (lang == 'ar') return 'منذ ${diff.inMinutes} د';
      if (lang == 'en') return '${diff.inMinutes}m ago';
      return 'Il y a ${diff.inMinutes} min';
    } else if (diff.inHours < 24) {
      if (lang == 'ar') return 'منذ ${diff.inHours} س';
      if (lang == 'en') return '${diff.inHours}h ago';
      return 'Il y a ${diff.inHours} h';
    } else if (diff.inDays < 7) {
      if (lang == 'ar') return 'منذ ${diff.inDays} ي';
      if (lang == 'en') return '${diff.inDays}d ago';
      return 'Il y a ${diff.inDays} j';
    }
    return '';
  }

  // Helper methods
  Future<void> _pickFiles() async {
    try {
      final result = await FilePicker.platform.pickFiles(
        allowMultiple: true,
        withData: true,
        type: FileType.custom,
        allowedExtensions: ['pdf', 'doc', 'docx', 'jpg', 'jpeg', 'png', 'gif'],
      );

      if (result != null) {
        setState(() {
          _attachedFiles.addAll(result.files);
        });
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Erreur lors de la sélection des fichiers: $e'),
          ),
        );
      }
    }
  }

  Future<void> _submitSuggestion() async {
    if (_titleController.text.trim().isEmpty ||
        _contentController.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Veuillez remplir tous les champs')),
      );
      return;
    }

    setState(() {
      _isSubmitting = true;
    });

    try {
      final supabase = Supabase.instance.client;
      final userId = supabase.auth.currentUser?.id;

      if (userId == null) throw Exception('Non authentifié');

      // Upload files if any
      List<String>? attachmentUrls;
      List<String>? attachmentNames;
      List<String>? attachmentTypes;

      if (_attachedFiles.isNotEmpty) {
        attachmentUrls = [];
        attachmentNames = [];
        attachmentTypes = [];

        for (final file in _attachedFiles) {
          try {
            final bytes = file.bytes;
            if (bytes != null) {
              final timestamp = DateTime.now().millisecondsSinceEpoch;
              final storePath = '$userId/${timestamp}_${file.name}';

              await supabase.storage
                  .from('suggestions')
                  .uploadBinary(storePath, bytes);

              final url = supabase.storage
                  .from('suggestions')
                  .getPublicUrl(storePath);

              attachmentUrls.add(url);
              attachmentNames.add(file.name);
              attachmentTypes.add(file.extension ?? '');
            }
          } catch (e) {
            debugPrint('Error uploading file: $e');
          }
        }
      }

      // Create suggestion using repository
      await ref
          .read(suggestionRepositoryProvider)
          .createSuggestion(
            title: _titleController.text.trim(),
            body: _contentController.text.trim(),
            attachmentUrls: attachmentUrls,
            attachmentNames: attachmentNames,
            attachmentTypes: attachmentTypes,
          );

      // Clear form
      _titleController.clear();
      _contentController.clear();
      setState(() {
        _attachedFiles.clear();
      });

      // Refresh list
      ref.invalidate(suggestionsProvider);

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Suggestion envoyée avec succès!'),
            backgroundColor: Colors.green,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Erreur: $e')));
      }
    } finally {
      if (mounted) {
        setState(() {
          _isSubmitting = false;
        });
      }
    }
  }

  void _showSuggestionDetail(Suggestion suggestion) {
    if (suggestion.replies.isNotEmpty || suggestion.isRead) {
      ref.read(readRepliedSuggestionsProvider.notifier).markAsRead(suggestion.id);
    }
    final l10n = AppLocalizations.of(context);
    final typeColor = _getTypeColor(suggestion.suggestionType, suggestion.title, l10n);
    final typeIcon = _getTypeIcon(suggestion.suggestionType, suggestion.title, l10n);
    final typeLabel = _getTypeLabel(suggestion.suggestionType, l10n, suggestion.title);

    DetailModalSheet.show(
      context: context,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header with category icon, type pill, and date
          Row(
            children: [
              Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [typeColor, typeColor.withValues(alpha: 0.7)],
                  ),
                  borderRadius: BorderRadius.circular(16),
                  boxShadow: [
                    BoxShadow(
                      color: typeColor.withValues(alpha: 0.3),
                      blurRadius: 12,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: Icon(typeIcon, color: Colors.white, size: 28),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: typeColor.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        typeLabel,
                        style: ArabicTypography.subtitleStyle(
                          context,
                          text: typeLabel,
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: typeColor,
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      l10n.formatAnnouncementDateTime(
                        suggestion.createdAt,
                      ),
                      style: ArabicTypography.bodyStyle(
                        context,
                        fontSize: 12,
                        color: Colors.grey[600],
                        height: 1.2,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),
          // Body
          Text(
            suggestion.body,
            style: ArabicTypography.bodyStyle(
              context,
              text: suggestion.body,
              fontSize: 15,
              fontWeight: FontWeight.w500,
              color: Colors.grey[700],
              height: 1.6,
            ),
          ),
          // Attachments
          if (suggestion.attachments.isNotEmpty) ...[
            const SizedBox(height: 12),
            ...suggestion.attachments.map((att) {
              return Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: _buildDetailAttachment(att),
              );
            }),
          ],
          // Replies
          if (suggestion.replies.isNotEmpty) ...[
            const SizedBox(height: 24),
            Text(
              l10n.adminResponse,
              style: ArabicTypography.subtitleStyle(
                context,
                text: l10n.adminResponse,
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: const Color(0xFF1F2937),
              ),
            ),
            const SizedBox(height: 12),
            ...suggestion.replies.map((reply) {
              return Container(
                margin: const EdgeInsets.only(bottom: 12),
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: const Color(0xFF8B5CF6).withValues(alpha: 0.05),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 32,
                          height: 32,
                          decoration: BoxDecoration(
                            gradient: const LinearGradient(
                              colors: [Color(0xFF8B5CF6), Color(0xFF6366F1)],
                            ),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: const Icon(
                            Icons.admin_panel_settings,
                            size: 18,
                            color: Colors.white,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          l10n.translate('administration'),
                          style: ArabicTypography.subtitleStyle(
                            context,
                            text: l10n.translate('administration'),
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: const Color(0xFF1F2937),
                          ),
                        ),
                        const Spacer(),
                        Text(
                          _formatDate(reply.createdAt, l10n.locale.languageCode),
                          style: TextStyle(
                            fontSize: 11,
                            color: Colors.grey[600],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Text(
                      reply.replyText,
                      style: ArabicTypography.bodyStyle(
                        context,
                        text: reply.replyText,
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                        color: Colors.grey[800],
                        height: 1.5,
                      ),
                    ),
                  ],
                ),
              );
            }),
          ],
        ],
      ),
    );
  }

  Widget _buildBadge(String label, Color color, [IconData? icon]) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 12, color: color),
            const SizedBox(width: 4),
          ],
          Text(
            label,
            style: TextStyle(
              fontSize: 10,
              color: color,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAttachmentImagePreview(
    String url, {
    double? width,
    required double placeholderHeight,
    BorderRadius? borderRadius,
    required Widget Function(BuildContext, Object, StackTrace?) errorBuilder,
  }) {
    if (!kIsWeb && url.isNotEmpty && !url.startsWith('http')) {
      return Image.file(
        File(url),
        width: width,
        fit: BoxFit.cover,
        errorBuilder: errorBuilder,
      );
    }
    return SkeletonNetworkImage(
      imageUrl: url,
      width: width,
      height: width == double.infinity ? null : double.infinity,
      placeholderHeight: placeholderHeight,
      borderRadius: borderRadius,
      fit: BoxFit.cover,
      showPlaceholderIcon: borderRadius != null,
      errorBuilder: errorBuilder,
    );
  }

  Widget _buildImageThumbnail({
    required List<SuggestionAttachment> imageAttachments,
    required int initialIndex,
  }) {
    return BouncingWrapper(
      shrinkScale: 0.90,
      overshootScale: 1.10,
      onTap: () => _showImageViewer(imageAttachments, initialIndex),
      child: Container(
        width: 48,
        height: 48,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(10),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.1),
              blurRadius: 6,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: Stack(
            fit: StackFit.expand,
            children: [
              _buildAttachmentImagePreview(
                imageAttachments[initialIndex].fileUrl,
                placeholderHeight: 48,
                errorBuilder: (context, error, stackTrace) => Container(
                  color: Colors.grey[200],
                  child: Icon(
                    Icons.image_outlined,
                    size: 18,
                    color: Colors.grey[400],
                  ),
                ),
              ),
              if (imageAttachments.length > 1)
                Positioned(
                  bottom: 2,
                  right: 2,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 4,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.7),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      '+${imageAttachments.length - 1}',
                      style: const TextStyle(
                        fontSize: 9,
                        fontWeight: FontWeight.bold,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildDetailAttachment(SuggestionAttachment attachment) {
    final l10n = AppLocalizations.of(context);
    final isImage = _isImageAttachment(attachment);
    final url = attachment.fileUrl;
    final fileName = _getCleanFileName(attachment);

    if (isImage) {
      return BouncingWrapper(
        shrinkScale: 0.94,
        overshootScale: 1.05,
        onTap: () => _showImageViewer([attachment], 0),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(16),
          child: _buildAttachmentImagePreview(
            url,
            width: double.infinity,
            placeholderHeight: 200,
            borderRadius: BorderRadius.circular(16),
            errorBuilder: (context, error, stackTrace) => Container(
              height: 100,
              decoration: BoxDecoration(
                color: Colors.grey[100],
                borderRadius: BorderRadius.circular(16),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.broken_image, color: Colors.grey[400]),
                  const SizedBox(width: 8),
                  Text(
                    'Image non disponible',
                    style: TextStyle(color: Colors.grey[500]),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.purple.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          Expanded(
            child: BouncingWrapper(
              behavior: HitTestBehavior.opaque,
              shrinkScale: 0.96,
              overshootScale: 1.04,
              onTap: () => FileDownloadHelper.viewFile(
                context: context,
                url: url,
                fileName: fileName,
              ),
              child: Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: Colors.purple.withValues(alpha: 0.2),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(
                      _getAttachmentIcon(attachment),
                      size: 22,
                      color: Colors.purple[700],
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          fileName,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: Colors.purple[800],
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 3),
                        Text(
                          l10n.tapToDownload,
                          style: TextStyle(
                            fontSize: 11.5,
                            color: Colors.purple[600],
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 8),
          BouncingWrapper(
            shrinkScale: 0.82,
            overshootScale: 1.18,
            onTap: () {
              Navigator.of(context, rootNavigator: true).pop();
              FileDownloadHelper.downloadFile(
                context: context,
                url: url,
                fileName: fileName,
              );
            },
            child: Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: Colors.purple.withValues(alpha: 0.15),
                shape: BoxShape.circle,
              ),
              child: Icon(
                Icons.download_rounded,
                size: 20,
                color: Colors.purple[700],
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _showImageViewer(
    List<SuggestionAttachment> imageAttachments,
    int initialIndex,
  ) {
    final remoteUrls = imageAttachments
        .map((a) => a.fileUrl)
        .where((u) => u.startsWith('http'))
        .toList();
    if (remoteUrls.isEmpty) return;
    IosPhotoGalleryViewer.show(
      context: context,
      imageUrls: remoteUrls,
      initialIndex: initialIndex.clamp(0, remoteUrls.length - 1),
    );
  }

  Future<void> _openAttachment(String url) async {
    final uri = Uri.parse(url);
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } else if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Impossible d\'ouvrir le fichier'),
          backgroundColor: Colors.red,
        ),
      );
    }
  }

  bool _isImageAttachment(SuggestionAttachment attachment) {
    final type = attachment.fileType?.toLowerCase() ?? '';
    return type.startsWith('image/') ||
        _isImagePath(type) ||
        _isImagePath(attachment.fileName) ||
        _isImagePath(attachment.fileUrl);
  }

  bool _isImagePath(String value) {
    final parsed = Uri.tryParse(value);
    final lower = (parsed?.path.isNotEmpty == true ? parsed!.path : value)
        .toLowerCase();
    return lower.endsWith('.jpg') ||
        lower.endsWith('.jpeg') ||
        lower.endsWith('.png') ||
        lower.endsWith('.gif') ||
        lower.endsWith('.webp');
  }

  IconData _getAttachmentIcon(SuggestionAttachment attachment) {
    final value =
        '${attachment.fileName} ${attachment.fileType} ${attachment.fileUrl}'
            .toLowerCase();
    if (value.contains('pdf')) return Icons.picture_as_pdf_rounded;
    if (value.contains('doc')) return Icons.description_rounded;
    if (value.contains('xls')) return Icons.table_chart_rounded;
    if (value.contains('ppt')) return Icons.slideshow_rounded;
    return Icons.insert_drive_file_rounded;
  }

  String _getCleanFileName(SuggestionAttachment attachment) {
    if (attachment.fileName.isNotEmpty) return attachment.fileName;

    try {
      final uri = Uri.parse(attachment.fileUrl);
      if (uri.pathSegments.isNotEmpty) {
        return Uri.decodeComponent(uri.pathSegments.last);
      }
    } catch (_) {
      // Fall through to generic label.
    }

    return 'Fichier joint';
  }

    String _getDetailTitle(Suggestion suggestion, AppLocalizations l10n) {
    final typeCandidate = suggestion.suggestionType.isNotEmpty && suggestion.suggestionType != 'general'
        ? suggestion.suggestionType
        : suggestion.title;
    final localized = l10n.getSuggestionType(typeCandidate);
    if (localized.isNotEmpty && !localized.startsWith('st_')) {
      return localized;
    }
    final localizedFromTitle = l10n.getSuggestionType(suggestion.title);
    if (localizedFromTitle.isNotEmpty && !localizedFromTitle.startsWith('st_')) {
      return localizedFromTitle;
    }
    return suggestion.title.isNotEmpty ? suggestion.title : l10n.suggestions;
  }

  String _getTypeLabel(String type, [AppLocalizations? l10n, String? fallbackTitle]) {
    if (l10n != null) {
      if ((type.isEmpty || type == 'general') && fallbackTitle != null && fallbackTitle.isNotEmpty) {
        return l10n.getShortSuggestionType(fallbackTitle);
      }
      return l10n.getShortSuggestionType(type);
    }
    switch (type) {
      case 'reclamation_note':
        return 'Note';
      case 'absence':
        return 'Absence';
      case 'emploi_temps':
        return 'EDT';
      case 'inscription':
        return 'Inscription';
      case 'paiement':
        return 'Paiement';
      case 'stage':
        return 'Stage/PFE';
      case 'orientation':
        return 'Orientation';
      case 'bourse':
        return 'Bourse';
      case 'transport':
        return 'Transport';
      case 'restauration':
        return 'Resto';
      case 'bibliotheque':
        return 'Biblio';
      case 'vie_universitaire':
        return 'Vie univ.';
      case 'infrastructure':
        return 'Infra.';
      case 'securite':
        return 'Sécurité';
      case 'autre':
        return 'Autre';
      default:
        return 'Général';
    }
  }

  IconData _getTypeIcon(String type, [String? fallbackTitle, AppLocalizations? l10n]) {
    final lower = type.trim().toLowerCase();
    final norm = l10n?.normalizeSuggestionType(lower.isNotEmpty && lower != 'general' ? lower : (fallbackTitle ?? '')) ??
        lower;
    switch (norm) {
      case 'reclamation_note':
      case 'note':
        return Icons.grading_rounded;
      case 'absence':
        return Icons.event_busy_rounded;
      case 'schedule':
      case 'emploi_temps':
        return Icons.calendar_month_rounded;
      case 'academic':
      case 'pedagogie':
      case 'cours':
        return Icons.school_rounded;
      case 'equipment':
      case 'materiel':
        return Icons.devices_other_rounded;
      case 'inscription':
        return Icons.app_registration_rounded;
      case 'paiement':
      case 'payment':
        return Icons.payment_rounded;
      case 'orientation':
        return Icons.explore_rounded;
      case 'bourse':
        return Icons.savings_rounded;
      case 'transport':
        return Icons.directions_bus_rounded;
      case 'cafeteria':
      case 'restauration':
      case 'resto':
        return Icons.restaurant_rounded;
      case 'bibliotheque':
      case 'library':
        return Icons.local_library_rounded;
      case 'vie_universitaire':
      case 'club':
      case 'campus':
        return Icons.groups_rounded;
      case 'infrastructure':
      case 'infra':
        return Icons.apartment_rounded;
      case 'ecology':
      case 'environnement':
        return Icons.eco_rounded;
      case 'securite':
      case 'security':
        return Icons.security_rounded;
      case 'stage':
      case 'pfe':
        return Icons.work_rounded;
      case 'administrative':
      case 'admin':
        return Icons.description_rounded;
      case 'autre':
        return Icons.more_horiz_rounded;
      default:
        if (fallbackTitle != null && fallbackTitle.isNotEmpty) {
          final titleLower = fallbackTitle.toLowerCase();
          if (titleLower.contains('note') || titleLower.contains('reclamation')) return Icons.grading_rounded;
          if (titleLower.contains('absence') || titleLower.contains('retard')) return Icons.event_busy_rounded;
          if (titleLower.contains('horaire') || titleLower.contains('heure') || titleLower.contains('salle') || titleLower.contains('planning')) return Icons.calendar_month_rounded;
          if (titleLower.contains('bac') || titleLower.contains('examen') || titleLower.contains('cours') || titleLower.contains('révision') || titleLower.contains('scientifique') || titleLower.contains('stress')) return Icons.school_rounded;
          if (titleLower.contains('tablette') || titleLower.contains('ordinateur') || titleLower.contains('prise') || titleLower.contains('wifi') || titleLower.contains('matériel')) return Icons.devices_other_rounded;
          if (titleLower.contains('fruit') || titleLower.contains('cafétéria') || titleLower.contains('cantine') || titleLower.contains('repas')) return Icons.restaurant_rounded;
          if (titleLower.contains('club') || titleLower.contains('débat') || titleLower.contains('journal') || titleLower.contains('atelier')) return Icons.groups_rounded;
          if (titleLower.contains('banc') || titleLower.contains('cour') || titleLower.contains('tri') || titleLower.contains('poubelle') || titleLower.contains('bâtiment')) return Icons.apartment_rounded;
          if (titleLower.contains('bus') || titleLower.contains('transport')) return Icons.directions_bus_rounded;
          if (titleLower.contains('bourse') || titleLower.contains('aide')) return Icons.savings_rounded;
        }
        return Icons.lightbulb_rounded;
    }
  }

  Color _getTypeColor(String type, [String? fallbackTitle, AppLocalizations? l10n]) {
    final lower = type.trim().toLowerCase();
    final norm = l10n?.normalizeSuggestionType(lower.isNotEmpty && lower != 'general' ? lower : (fallbackTitle ?? '')) ??
        lower;
    switch (norm) {
      case 'reclamation_note':
      case 'note':
        return const Color(0xFFEF4444);
      case 'absence':
        return const Color(0xFFF59E0B);
      case 'schedule':
      case 'emploi_temps':
        return const Color(0xFF0284C7);
      case 'academic':
      case 'pedagogie':
      case 'cours':
        return const Color(0xFF3B82F6);
      case 'equipment':
      case 'materiel':
        return const Color(0xFF0D9488);
      case 'inscription':
        return const Color(0xFF8B5CF6);
      case 'paiement':
      case 'payment':
        return const Color(0xFF10B981);
      case 'orientation':
        return const Color(0xFFEC4899);
      case 'bourse':
        return const Color(0xFF14B8A6);
      case 'transport':
        return const Color(0xFF78716C);
      case 'cafeteria':
      case 'restauration':
      case 'resto':
        return const Color(0xFFEAB308);
      case 'bibliotheque':
      case 'library':
        return const Color(0xFF0EA5E9);
      case 'vie_universitaire':
      case 'club':
      case 'campus':
        return const Color(0xFFA855F7);
      case 'infrastructure':
      case 'infra':
        return const Color(0xFF64748B);
      case 'ecology':
      case 'environnement':
        return const Color(0xFF10B981);
      case 'securite':
      case 'security':
        return const Color(0xFFDC2626);
      case 'stage':
      case 'pfe':
        return const Color(0xFF6366F1);
      case 'administrative':
      case 'admin':
        return const Color(0xFFE11D48);
      case 'autre':
        return const Color(0xFF6B7280);
      default:
        if (fallbackTitle != null && fallbackTitle.isNotEmpty) {
          final titleLower = fallbackTitle.toLowerCase();
          if (titleLower.contains('note') || titleLower.contains('reclamation')) return const Color(0xFFEF4444);
          if (titleLower.contains('absence') || titleLower.contains('retard')) return const Color(0xFFF59E0B);
          if (titleLower.contains('horaire') || titleLower.contains('heure') || titleLower.contains('salle') || titleLower.contains('planning')) return const Color(0xFF0284C7);
          if (titleLower.contains('bac') || titleLower.contains('examen') || titleLower.contains('cours') || titleLower.contains('révision') || titleLower.contains('scientifique') || titleLower.contains('stress')) return const Color(0xFF3B82F6);
          if (titleLower.contains('tablette') || titleLower.contains('ordinateur') || titleLower.contains('prise') || titleLower.contains('wifi') || titleLower.contains('matériel')) return const Color(0xFF0D9488);
          if (titleLower.contains('fruit') || titleLower.contains('cafétéria') || titleLower.contains('cantine') || titleLower.contains('repas')) return const Color(0xFFEAB308);
          if (titleLower.contains('club') || titleLower.contains('débat') || titleLower.contains('journal') || titleLower.contains('atelier')) return const Color(0xFFA855F7);
          if (titleLower.contains('banc') || titleLower.contains('cour') || titleLower.contains('tri') || titleLower.contains('poubelle') || titleLower.contains('bâtiment')) return const Color(0xFF64748B);
          if (titleLower.contains('bus') || titleLower.contains('transport')) return const Color(0xFF78716C);
          if (titleLower.contains('bourse') || titleLower.contains('aide')) return const Color(0xFF14B8A6);
        }
        return const Color(0xFF0284C7);
    }
  }

  String _formatDate(DateTime date, [String? langCode]) {
    final now = DateTime.now();
    final diff = now.difference(date);
    final lang = langCode ?? 'fr';

    if (diff.inDays == 0) {
      return DateFormat('HH:mm').format(date);
    } else if (diff.inDays == 1) {
      if (lang == 'ar') return 'أمس';
      if (lang == 'en') return 'Yesterday';
      return 'Hier';
    } else if (diff.inDays < 7) {
      if (lang == 'ar') return '${diff.inDays} أيام';
      if (lang == 'en') return '${diff.inDays}d';
      return '${diff.inDays}j';
    } else {
      if (lang == 'ar') {
        return ArabicTypography.toLatinDigits(DateFormat('d MMMM yyyy', 'ar').format(date));
      } else if (lang == 'en') {
        return '\u200E${DateFormat('d MMMM yyyy', 'en').format(date)}\u200E';
      } else {
        return '\u200E${DateFormat('d MMMM yyyy', 'fr').format(date)}\u200E';
      }
    }
  }

  Widget _buildHighlightedText(
    String text,
    String query,
    TextStyle style, {
    int? maxLines,
    TextOverflow? overflow,
  }) {
    if (query.isEmpty) {
      return Text(text, style: style, maxLines: maxLines, overflow: overflow);
    }
    final lower = text.toLowerCase();
    final q = query.toLowerCase();
    final matches = <int>[];
    int start = 0;
    while (true) {
      final idx = lower.indexOf(q, start);
      if (idx == -1) break;
      matches.add(idx);
      start = idx + q.length;
    }
    if (matches.isEmpty) {
      return Text(text, style: style, maxLines: maxLines, overflow: overflow);
    }
    final spans = <InlineSpan>[];
    int cursor = 0;
    for (final matchStart in matches) {
      if (matchStart > cursor) {
        spans.add(TextSpan(text: text.substring(cursor, matchStart)));
      }
      spans.add(
        WidgetSpan(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
            decoration: BoxDecoration(
              color: const Color(0xFFFF2D78).withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(4),
            ),
            child: Text(
              text.substring(matchStart, matchStart + q.length),
              style: style.copyWith(
                color: const Color(0xFFFF2D78),
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ),
      );
      cursor = matchStart + q.length;
    }
    if (cursor < text.length) {
      spans.add(TextSpan(text: text.substring(cursor)));
    }
    return Text.rich(
      TextSpan(children: spans, style: style),
      maxLines: maxLines ?? 1,
      overflow: overflow ?? TextOverflow.clip,
    );
  }

  Widget _buildAnimatedHeader(AppLocalizations l10n) {
    return AnimatedBuilder(
      animation: _searchAnimationController,
      builder: (context, child) {
        final slideValue = _searchAnimationController.value;
        final fadeOut = 1.0 - slideValue;
        final fadeIn = slideValue;
        final screenW = MediaQuery.sizeOf(context).width;
        final scale = (screenW / 440.0).clamp(0.72, 1.15);
        final iconBoxSize = (56.0 * scale).clamp(44.0, 56.0);
        final iconSize = (28.0 * scale).clamp(22.0, 28.0);
        final titleSize = (28.0 * (1.0 + (scale - 1.0) * 0.75)).clamp(19.0, 28.0);
        final subtitleSize = (14.0 * (1.0 + (scale - 1.0) * 0.75)).clamp(11.5, 14.0);
        final searchBtnSize = (50.0 * scale).clamp(44.0, 50.0);
        final isAr = l10n.locale.languageCode == 'ar';
        final headerBlur = slideValue * 14.0;

        return SizedBox(
          height: 76,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              // Normal header - slides out and blurs on hiding / un-blurs on showing
              Transform.translate(
                offset: Offset(-60 * slideValue, 0),
                child: GlassEffectHelper.adaptiveMotionBlur(
                  sigma: headerBlur,
                  child: Opacity(
                    opacity: fadeOut.clamp(0.0, 1.0),
                    child: Row(
                    children: [
                      Transform.scale(
                        scale: 1.0 - (0.3 * slideValue),
                        child: Container(
                          width: iconBoxSize,
                          height: iconBoxSize,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            gradient: const LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: [Color(0xFF06B6D4), Color(0xFF0284C7)],
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: const Color(0xFF06B6D4).withValues(alpha: 0.4),
                                blurRadius: 20 * scale,
                                offset: Offset(0, 8 * scale),
                              ),
                            ],
                          ),
                          child: Icon(
                            Icons.lightbulb_rounded,
                            color: Colors.white,
                            size: iconSize,
                          ),
                        ),
                      ),
                      SizedBox(width: (16 * scale).clamp(10.0, 16.0)),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: isAr
                                  ? Alignment.centerRight
                                  : Alignment.centerLeft,
                              child: Text(
                                l10n.suggestions,
                                style: ArabicTypography.headerStyle(
                                  context,
                                  fontSize: titleSize,
                                  fontWeight: FontWeight.w900,
                                  color: const Color(0xFF1F2937),
                                  letterSpacing: -0.8,
                                ),
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              l10n.shareIdeas,
                              style: ArabicTypography.subtitleStyle(
                                context,
                                fontSize: subtitleSize,
                                fontWeight: FontWeight.w500,
                                color: const Color(0xFF1F2937),
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                      BouncingWrapper(
                        shrinkScale: 0.86,
                        hitPadding: const EdgeInsets.all(8),
                        onTap: _toggleSearch,
                        child: Container(
                          width: searchBtnSize,
                          height: searchBtnSize,
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.95),
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: Colors.black.withValues(alpha: 0.08),
                              width: 1.2,
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.10),
                                blurRadius: 16,
                                offset: const Offset(0, 5),
                              ),
                            ],
                          ),
                          child: Icon(
                            Icons.search_rounded,
                            color: Colors.grey[800],
                            size: (26 * scale).clamp(22.0, 26.0),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            // Search bar - starts exactly at search button level and expands across
            LayoutBuilder(
              builder: (context, constraints) {
                final totalWidth = constraints.maxWidth;
                final searchOriginOffset = isAr
                    ? -(totalWidth - searchBtnSize)
                    : (totalWidth - searchBtnSize);
                return Transform.translate(
                  offset: Offset(
                    searchOriginOffset * (1.0 - slideValue),
                    0,
                  ),
                  child: Opacity(
                    opacity: fadeIn.clamp(0.0, 1.0),
                    child: Row(
                    children: [
                      BouncingWrapper(
                        shrinkScale: 0.86,
                        hitPadding: const EdgeInsets.all(8),
                        onTap: _toggleSearch,
                        child: Container(
                          width: searchBtnSize,
                          height: searchBtnSize,
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.95),
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: Colors.black.withValues(alpha: 0.08),
                              width: 1.2,
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.10),
                                blurRadius: 16,
                                offset: const Offset(0, 5),
                              ),
                            ],
                          ),
                          child: Icon(
                            Icons.close_rounded,
                            color: Colors.grey[800],
                            size: (26 * scale).clamp(22.0, 26.0),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      // Search field - pill shaped
                      Expanded(
                        child: Container(
                          height: searchBtnSize,
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.98),
                            borderRadius: BorderRadius.circular(searchBtnSize / 2),
                            border: Border.all(
                              color: Colors.black.withValues(alpha: 0.08),
                              width: 1.2,
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.10),
                                blurRadius: 18,
                                offset: const Offset(0, 5),
                              ),
                            ],
                          ),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              const SizedBox(width: 16),
                              Icon(
                                Icons.search_rounded,
                                color: Colors.grey[600],
                                size: 24,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Center(
                                  child: DynamicBidiDirectionBuilder(
                                    controller: _searchController,
                                    builder: (context, inputDirection) => TextField(
                                      controller: _searchController,
                                      focusNode: _searchFocusNode,
                                      textDirection: inputDirection,
                                      textAlign: BidiTextHelper.resolveInputAlign(
                                        isRtlUi: ArabicTypography.isArabic(context),
                                        inputDirection: inputDirection,
                                      ),
                                      cursorColor: Colors.grey[800],
                                      textAlignVertical: TextAlignVertical.center,
                                      onChanged: (value) => setState(
                                        () => _searchQuery = value.toLowerCase(),
                                      ),
                                      style: ArabicTypography.bodyStyle(
                                        context,
                                        text: _searchController.text,
                                        fontSize: 16,
                                        fontWeight: FontWeight.w700,
                                        color: Colors.grey[900],
                                      ),
                                      decoration: InputDecoration(
                                        hintText: AppLocalizations.of(context).search,
                                        hintStyle: ArabicTypography.bodyStyle(
                                          context,
                                          color: Colors.grey[500],
                                          fontSize: 16,
                                          fontWeight: FontWeight.w600,
                                        ),
                                        filled: false,
                                        border: InputBorder.none,
                                        enabledBorder: InputBorder.none,
                                        focusedBorder: InputBorder.none,
                                        isDense: true,
                                        isCollapsed: true,
                                        contentPadding: EdgeInsets.zero,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              if (_searchQuery.isNotEmpty)
                                GestureDetector(
                                  onTap: () {
                                    _searchController.clear();
                                    setState(() => _searchQuery = '');
                                  },
                                  child: Container(
                                    margin: const EdgeInsetsDirectional.only(end: 8),
                                    padding: const EdgeInsets.all(6),
                                    decoration: BoxDecoration(
                                      color: Colors.grey[200],
                                      shape: BoxShape.circle,
                                    ),
                                    child: Icon(
                                      Icons.close_rounded,
                                      color: Colors.grey[600],
                                      size: 22,
                                    ),
                                  ),
                                )
                              else
                                const SizedBox(width: 16),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
            ],
          ),
        );
      },
    );
  }
}
