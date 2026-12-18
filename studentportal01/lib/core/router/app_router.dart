import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../presentation/screens/auth/login_screen.dart';
import '../../presentation/screens/home/home_screen.dart';
import '../../presentation/screens/notifications/notifications_screen.dart';
import '../../presentation/screens/messages/messages_screen_new.dart';
import '../../presentation/screens/suggestions/suggestions_screen_new.dart';
import '../../presentation/screens/suggestions/write_suggestion_screen.dart';
import '../../presentation/screens/absences/absences_screen.dart';
import '../../presentation/screens/absences/absence_detail_screen.dart';
import '../../presentation/screens/resultats/resultats_screen_v2.dart';
import '../../presentation/screens/emploi/emploi_screen.dart';
import '../../presentation/screens/mon_solde/mon_solde_screen.dart';
import '../../presentation/screens/documents/documents_screen.dart';
import '../../presentation/screens/profile/profile_screen.dart';
import '../../presentation/screens/settings/settings_screen.dart';
import '../../presentation/screens/contact/contact_screen.dart';
import '../../presentation/screens/about/about_screen.dart';
import '../../presentation/screens/bug_report/report_bug_screen.dart';
import '../../presentation/screens/ai_chat/ai_chat_screen.dart';
import '../../presentation/screens/shell/main_shell_screen.dart';
import '../../presentation/widgets/adaptive_glass.dart';
import '../../presentation/widgets/bubble_nav_bar.dart';
import '../../presentation/widgets/home_side_drawer.dart';
import '../../presentation/widgets/ios_edge_swipe_back.dart';
import '../../presentation/providers/nav_bar_provider.dart';
import '../../presentation/widgets/bouncy_dropdown_selector.dart';

// Navigator keys for clean overlay/popup dismissal across tabs
final rootNavigatorKey = GlobalKey<NavigatorState>(debugLabel: 'rootNav');
final shellNavigatorKey = GlobalKey<NavigatorState>(debugLabel: 'shellNav');
final bubbleNavBarKey = GlobalKey(debugLabel: 'bubbleNavBar');

/// Dismisses any open menus, dialogs, bottom sheets or popup overlays
void dismissAllOverlaysAndPopups() {
  BouncyDropdownSelector.closeAll();
  try {
    final rootNav = rootNavigatorKey.currentState;
    while (rootNav != null && rootNav.canPop()) {
      rootNav.pop();
    }
  } catch (_) {}
  try {
    final shellNav = shellNavigatorKey.currentState;
    while (shellNav != null && shellNav.canPop()) {
      shellNav.pop();
    }
  } catch (_) {}
}

// Helper to determine the nav bar index based on current location
int _getNavBarIndex(String location) {
  if (location == '/') return 0;
  if (location == '/messages') return 1;
  if (location == '/notifications') return 2;
  if (location == '/ai-chat') return 3;
  return 0;
}

Widget _getWidgetForRoute(String route) {
  switch (route) {
    case '/messages':
      return const MessagesScreen();
    case '/notifications':
      return const NotificationsScreen();
    case '/suggestions':
      return const SuggestionsScreen();
    case '/absences':
      return const AbsencesScreen();
    case '/resultats':
      return const ResultatsScreenV2();
    case '/emploi':
      return const EmploiScreen();
    case '/mon-solde':
      return const MonSoldeScreen();
    case '/documents':
      return const DocumentsScreen();
    case '/profile':
      return const ProfileScreen();
    case '/settings':
      return const SettingsScreen();
    case '/contact':
      return const ContactScreen();
    case '/about':
      return const AboutScreen();
    case '/':
    default:
      return const HomeScreen();
  }
}


final appRouterProvider = Provider<GoRouter>((ref) {
  return GoRouter(
    navigatorKey: rootNavigatorKey,
    initialLocation: '/',
    redirect: (context, state) {
      final session = Supabase.instance.client.auth.currentSession;
      final isLoggedIn = session != null;
      final isLoginRoute = state.matchedLocation == '/login';

      if (!isLoggedIn && !isLoginRoute) {
        return '/login';
      }

      if (isLoggedIn && isLoginRoute) {
        return '/';
      }

      return null;
    },
    routes: [
      // Auth Routes
      GoRoute(
        path: '/login',
        name: 'login',
        builder: (context, state) => const LoginScreen(),
      ),

      ShellRoute(
        navigatorKey: shellNavigatorKey,
        builder: (context, state, child) {
          return Consumer(
            builder: (context, ref, _) {
              final fromAIChat = ref.watch(navigatedFromAIChatProvider);
              final isHome = state.matchedLocation == '/';
              final isAIChat = state.matchedLocation == '/ai-chat';
              final originRoute = ref.watch(aiChatOriginRouteProvider);
              final isCardExpanded = ref.watch(studentCardExpandedProvider);
              final isTimetableExpanded = ref.watch(timetableExpandedProvider);
              final isNavBarHidden = ref.watch(navBarHiddenProvider);
              final isWriteSuggestion =
                  state.matchedLocation == '/write-suggestion';
              final isReportBug = state.matchedLocation == '/report-bug';
              final isAbsenceDetail =
                  state.matchedLocation.startsWith('/absences/');
              final isSideNavPage = const [
                '/settings',
                '/contact',
                '/about',
                '/profile',
                '/report-bug',
              ].contains(state.matchedLocation);
              final hideNavBar = isWriteSuggestion ||
                  isReportBug ||
                  isAbsenceDetail ||
                  isAIChat ||
                  isCardExpanded ||
                  isTimetableExpanded ||
                  isNavBarHidden ||
                  isSideNavPage;

              final isDrawerOpen = ref.watch(sideDrawerOpenProvider);

              // Update origin route for AI chat when navigating other screens
              if (!isAIChat && !state.matchedLocation.startsWith('/ai-chat') && !fromAIChat) {
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (!context.mounted) return;
                  if (ref.read(aiChatOriginRouteProvider) != state.matchedLocation) {
                    ref.read(aiChatOriginRouteProvider.notifier).state = state.matchedLocation;
                  }
                });
              }

              // Track current and previous route for iOS-style card transitions
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (!context.mounted) return;
                final current = ref.read(currentRouteProvider);
                if (current != state.matchedLocation) {
                  ref.read(previousRouteProvider.notifier).state = current;
                  ref.read(currentRouteProvider.notifier).state = state.matchedLocation;
                }
              });

              const homeGradient = LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  Color(0xFFE8D5F2),
                  Color(0xFFD4C4E8),
                  Color(0xFFC9D6F0),
                  Color(0xFFE0EAF5),
                  Color(0xFFF0F5FA),
                ],
                stops: [0.0, 0.25, 0.5, 0.75, 1.0],
              );

              const aiChatGradient = LinearGradient(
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
              );

              final backSwipeInterceptor = ref.watch(backSwipeInterceptorProvider);

              final backgroundWidget = isWriteSuggestion
                  ? (fromAIChat ? const AIChatScreen() : const SuggestionsScreen())
                  : isReportBug
                      ? (fromAIChat ? const AIChatScreen() : const AboutScreen())
                      : isAbsenceDetail
                          ? (fromAIChat ? const AIChatScreen() : const AbsencesScreen())
                          : fromAIChat
                              ? const AIChatScreen()
                              : isAIChat
                                  ? _getWidgetForRoute(originRoute)
                                  : (isSideNavPage || isDrawerOpen)
                                      ? const Stack(
                                          children: [
                                            HomeScreen(),
                                            HomeSideDrawer(),
                                          ],
                                        )
                                      : const HomeScreen();

              final backgroundGradient = (fromAIChat || isSideNavPage || isAIChat)
                  ? aiChatGradient
                  : homeGradient;

              final onReturnCallback = fromAIChat
                  ? () {
                      ref.read(navigatedFromAIChatProvider.notifier).state = false;
                      context.go('/ai-chat');
                    }
                  : isWriteSuggestion
                      ? () => context.go('/suggestions')
                      : isReportBug
                          ? () => context.go('/about')
                          : isAbsenceDetail
                              ? () => context.go('/absences')
                              : isAIChat
                                  ? () {
                                      final origin = ref.read(aiChatOriginRouteProvider);
                                      context.go(origin);
                                    }
                  : (isSideNavPage || isDrawerOpen)
                      ? () {
                          ref.read(sideDrawerOpenProvider.notifier).state = true;
                          context.go('/');
                        }
                  : () {
                      if (Navigator.of(context).canPop()) {
                        Navigator.of(context).pop();
                      } else if (context.canPop()) {
                        context.pop();
                      } else {
                        context.go('/');
                      }
                    };

              return RealtimeNotificationWrapper(
                key: const ValueKey('realtime_notification_wrapper'),
                child: Scaffold(
                  extendBody: true,
                  resizeToAvoidBottomInset: false,
                  body: Stack(
                    children: [
                      RepaintBoundary(
                        key: const ValueKey('shell_body_layer'),
                        child: isHome
                            ? child
                            : IosEdgeSwipeBack(
                                key: ValueKey(state.matchedLocation),
                                backgroundPage: backgroundWidget,
                                backgroundGradient: backgroundGradient,
                                onReturn: onReturnCallback,
                                onInterceptSwipe: isAIChat
                                    ? () {
                                        final isKeyboardOpen =
                                            MediaQuery.of(context).viewInsets.bottom > 50;
                                        if (isKeyboardOpen) {
                                          FocusManager.instance.primaryFocus?.unfocus();
                                          return true;
                                        }
                                        return backSwipeInterceptor != null
                                            ? backSwipeInterceptor()
                                            : false;
                                      }
                                    : (isSideNavPage ? null : backSwipeInterceptor),
                                child: child,
                              ),
                      ),
                      if (!isSideNavPage)
                        Positioned(
                          key: const ValueKey('shell_nav_bar_positioned'),
                          left: 0,
                          right: 0,
                          bottom: 0,
                          child: RepaintBoundary(
                            child: AnimatedSlide(
                              duration: const Duration(milliseconds: 320),
                              curve: Curves.easeOutCubic,
                              offset: hideNavBar ? const Offset(0, 1.4) : Offset.zero,
                              child: AnimatedOpacity(
                                duration: const Duration(milliseconds: 220),
                                opacity: hideNavBar ? 0.0 : 1.0,
                                child: IgnorePointer(
                                  ignoring: hideNavBar,
                                  child: (isHome &&
                                          isDrawerOpen &&
                                          GlassEffectHelper.supportsExpensiveLiveBlur)
                                      ? ImageFiltered(
                                          imageFilter: ImageFilter.blur(
                                            sigmaX: 14.0,
                                            sigmaY: 14.0,
                                          ),
                                          child: BubbleNavBar(
                                            key: bubbleNavBarKey,
                                            currentIndex: _getNavBarIndex(
                                              state.matchedLocation,
                                            ),
                                          ),
                                        )
                                      : BubbleNavBar(
                                          key: bubbleNavBarKey,
                                          currentIndex: _getNavBarIndex(
                                            state.matchedLocation,
                                          ),
                                        ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      if (isHome)
                        const HomeSideDrawer(),
                    ],
                  ),
                ),
              );
            },
          );
        },
        routes: [
          // Main Nav Bar Routes
          GoRoute(
            path: '/',
            name: 'home',
            pageBuilder: (context, state) =>
                NoTransitionPage(child: const HomeScreen()),
          ),
          GoRoute(
            path: '/messages',
            name: 'messages',
            pageBuilder: (context, state) =>
                NoTransitionPage(
                  child: MessagesScreen(
                    initialMessageId: state.uri.queryParameters['id'],
                  ),
                ),
          ),
          GoRoute(
            path: '/notifications',
            name: 'notifications',
            pageBuilder: (context, state) =>
                NoTransitionPage(
                  child: NotificationsScreen(
                    initialNotificationId: state.uri.queryParameters['id'],
                  ),
                ),
          ),
          GoRoute(
            path: '/stats',
            redirect: (context, state) => '/resultats',
          ),
          GoRoute(
            path: '/courses',
            redirect: (context, state) => '/emploi',
          ),
          GoRoute(
            path: '/courses/:courseId',
            redirect: (context, state) => '/emploi',
          ),
          GoRoute(
            path: '/suggestions',
            name: 'suggestions',
            pageBuilder: (context, state) =>
                NoTransitionPage(child: const SuggestionsScreen()),
          ),
          GoRoute(
            path: '/write-suggestion',
            name: 'write-suggestion',
            pageBuilder: (context, state) =>
                NoTransitionPage(child: const WriteSuggestionScreen()),
          ),
          GoRoute(
            path: '/report-bug',
            name: 'report-bug',
            pageBuilder: (context, state) =>
                NoTransitionPage(child: const ReportBugScreen()),
          ),
          // Feature pages WITH nav bar
          GoRoute(
            path: '/absences',
            name: 'absences',
            pageBuilder: (context, state) =>
                NoTransitionPage(child: const AbsencesScreen()),
          ),
          GoRoute(
            path: '/absences/:offeringId',
            name: 'absence-detail',
            pageBuilder: (context, state) {
              final offeringId = state.pathParameters['offeringId']!;
              return NoTransitionPage(
                child: AbsenceDetailScreen(subjectOfferingId: offeringId),
              );
            },
          ),
          GoRoute(
            path: '/resultats',
            name: 'resultats',
            pageBuilder: (context, state) =>
                NoTransitionPage(child: const ResultatsScreenV2()),
          ),
          GoRoute(
            path: '/emploi',
            name: 'emploi',
            pageBuilder: (context, state) =>
                NoTransitionPage(child: const EmploiScreen()),
          ),
          GoRoute(
            path: '/mon-solde',
            name: 'mon-solde',
            pageBuilder: (context, state) =>
                NoTransitionPage(child: const MonSoldeScreen()),
          ),
          GoRoute(
            path: '/documents',
            name: 'documents',
            pageBuilder: (context, state) =>
                NoTransitionPage(
                  child: DocumentsScreen(
                    initialDocumentId: state.uri.queryParameters['id'],
                  ),
                ),
          ),
          GoRoute(
            path: '/profile',
            name: 'profile',
            pageBuilder: (context, state) =>
                NoTransitionPage(child: const ProfileScreen()),
          ),
          GoRoute(
            path: '/settings',
            name: 'settings',
            pageBuilder: (context, state) =>
                NoTransitionPage(child: const SettingsScreen()),
          ),
          GoRoute(
            path: '/contact',
            name: 'contact',
            pageBuilder: (context, state) =>
                NoTransitionPage(child: const ContactScreen()),
          ),
          GoRoute(
            path: '/about',
            name: 'about',
            pageBuilder: (context, state) =>
                NoTransitionPage(child: const AboutScreen()),
          ),
          GoRoute(
            path: '/ai-chat',
            name: 'ai-chat',
            pageBuilder: (context, state) =>
                NoTransitionPage(child: const AIChatScreen()),
          ),
        ],
      ),
    ],
    errorBuilder: (context, state) =>
        Scaffold(body: Center(child: Text('Page not found: ${state.error}'))),
  );
});
