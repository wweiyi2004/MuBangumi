import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/api/bangumi_api.dart';
import '../core/api/koma_http.dart';
import '../core/auth/auth_provider.dart';
import '../core/navigation/koma_navigator.dart';
import '../core/storage/app_database.dart';
import '../core/storage/legacy_migrator.dart';
import '../core/theme/koma_theme.dart';
import '../core/widgets/koma_brand.dart';
import '../core/widgets/koma_ui.dart';
import '../features/community/chat_room_screen.dart';
import '../features/community/community_screen.dart';
import '../features/community/data/pm_outbox_repository.dart';
import '../features/discover/discover_screen.dart';
import '../features/profile/profile_screen.dart';
import '../features/progress/progress_screen.dart';
import '../features/schedule/data/schedule_reminder_service.dart';
import '../features/sync/state/sync_controller.dart';
import '../features/sync/ui/progress_undo_bar.dart';
import '../features/timeline/timeline_screen.dart';
import '../features/updater/shorebird_patch_service.dart';
import '../features/updater/update_dialog.dart';
import '../features/updater/update_manager.dart';

class KomaShell extends ConsumerStatefulWidget {
  const KomaShell({super.key});

  @override
  ConsumerState<KomaShell> createState() => _KomaShellState();
}

class _KomaShellState extends ConsumerState<KomaShell>
    with SingleTickerProviderStateMixin {
  static const MethodChannel _deepLinkChannel = MethodChannel(
    'com.wweiyi.mubangumi/deeplink',
  );

  int _index = 0;
  bool _showSplash = true;
  bool _splashDismissed = false;
  bool _updateDialogShown = false;

  late final AnimationController _tabTransitionCtrl;
  late final CurvedAnimation _tabCurve;
  late final Animation<double> _tabOpacity;
  late final Animation<double> _tabScale;

  static const _tabs = [
    _NavItem(
      label: '追番',
      icon: Icons.grid_view_outlined,
      activeIcon: Icons.grid_view_rounded,
    ),
    _NavItem(
      label: '发现',
      icon: Icons.explore_outlined,
      activeIcon: Icons.explore_rounded,
    ),
    _NavItem(
      label: '时光',
      icon: Icons.auto_awesome_outlined,
      activeIcon: Icons.auto_awesome_rounded,
    ),
    _NavItem(
      label: '超展开',
      icon: Icons.forum_outlined,
      activeIcon: Icons.forum_rounded,
    ),
    _NavItem(
      label: '我的',
      icon: Icons.person_outline_rounded,
      activeIcon: Icons.person_rounded,
    ),
  ];

  @override
  void initState() {
    super.initState();
    _tabTransitionCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 190),
      value: 1.0,
    );
    _tabCurve = CurvedAnimation(
      parent: _tabTransitionCtrl,
      curve: Curves.easeOutCubic,
    );
    _tabOpacity = Tween<double>(begin: 0.25, end: 1.0).animate(_tabCurve);
    _tabScale = Tween<double>(begin: 0.985, end: 1.0).animate(_tabCurve);

    Future.delayed(const Duration(milliseconds: 620), () {
      if (mounted) setState(() => _showSplash = false);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _silentCheckUpdate();
      _initDeepLinks();
      _bootBackgroundServices();
      ref.read(unreadNotifyCountProvider.notifier).refresh();
    });
  }

  Future<void> _bootBackgroundServices() async {
    try {
      unawaited(KomaHttpPool.warmup(userAgent: komaUserAgent));
    } catch (_) {
      // Safe no-op in widget test environments.
    }
    try {
      final db = ref.read(appDatabaseProvider);
      await LegacyV2Migrator.runIfNeeded(db);
    } catch (_) {
      // Safe no-op in widget test environments without filesystem access.
    }
    try {
      await ref.read(pmOutboxRepositoryProvider).recoverInterruptedSends();
    } catch (_) {
      // Isolate outbox recovery so migration/platform errors never skip it.
    }
    try {
      await ScheduleReminderService.instance.ensureInitialized();
      ScheduleReminderService.instance.setTapHandler((payload) {
        if (mounted) {
          KomaNav.handleDeepLink(context, payload);
        }
      });
    } catch (_) {
      // Safe no-op on unsupported platforms or widget test environments.
    }
    try {
      // Silent Shorebird Dart hot-patch check (never force-restarts).
      await ref
          .read(shorebirdPatchProvider.notifier)
          .checkAndDownload(silent: true);
    } catch (_) {
      // Safe no-op when Shorebird engine is unavailable.
    }
  }

  Future<void> _initDeepLinks() async {
    try {
      _deepLinkChannel.setMethodCallHandler((call) async {
        if (call.method == 'onLink' && call.arguments is String && mounted) {
          final raw = call.arguments as String;
          await KomaNav.handleDeepLink(context, raw);
        }
      });
      final initial = await _deepLinkChannel.invokeMethod<String>(
        'getInitialLink',
      );
      if (initial != null && initial.isNotEmpty && mounted) {
        await Future<void>.delayed(const Duration(milliseconds: 260));
        if (mounted) {
          await KomaNav.handleDeepLink(context, initial);
        }
      }
    } catch (_) {
      // Safe no-op on non-Android platforms or unit tests.
    }
  }

  @override
  void dispose() {
    ScheduleReminderService.instance.setTapHandler(null);
    try {
      _deepLinkChannel.setMethodCallHandler(null);
    } catch (_) {}
    _tabCurve.dispose();
    _tabTransitionCtrl.dispose();
    super.dispose();
  }

  Future<void> _silentCheckUpdate() async {
    final notifier = ref.read(updateProvider.notifier);
    await notifier.checkForUpdates(silent: true);
    if (!mounted || _updateDialogShown) return;
    final st = ref.read(updateProvider);
    if (st.status == UpdateStatus.available && st.availableUpdate != null) {
      _updateDialogShown = true;
      await showUpdateDialog(context, st.availableUpdate!);
    }
  }

  Duration _motionDuration(int baseMs, KomaMotionLevel level) {
    return Duration(milliseconds: (baseMs * level.scale).round());
  }

  void _selectTab(int next) {
    if (next == _index) return;
    HapticFeedback.selectionClick();
    final motion = KomaColors.of(context).motionLevel;
    setState(() => _index = next);
    if (motion == KomaMotionLevel.reduced) {
      _tabTransitionCtrl.value = 1.0;
    } else {
      _tabTransitionCtrl.duration = _motionDuration(190, motion);
      _tabTransitionCtrl.forward(from: 0.0);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    final motion = c.motionLevel;
    final isReducedMotion = motion == KomaMotionLevel.reduced;
    final unreadChats = ref
        .watch(chatConversationsProvider)
        .fold<int>(0, (sum, conv) => sum + conv.unreadCount);
    final unreadNotify = ref.watch(unreadNotifyCountProvider);
    // Keep connectivity-aware offline sync watcher alive while app is open.
    ref.watch(pendingSyncProvider);

    ref.listen<AuthState>(authProvider, (prev, next) {
      if (prev?.isAuthenticated != next.isAuthenticated ||
          prev?.user?.handle != next.user?.handle) {
        ref.read(unreadNotifyCountProvider.notifier).refresh();
      }
    });

    final pages = [
      TickerMode(
        enabled: _index == 0,
        child: const RepaintBoundary(
          child: HeroMode(enabled: true, child: ProgressScreen()),
        ),
      ),
      TickerMode(
        enabled: _index == 1,
        child: const RepaintBoundary(
          child: HeroMode(enabled: true, child: DiscoverScreen()),
        ),
      ),
      TickerMode(
        enabled: _index == 2,
        child: const RepaintBoundary(
          child: HeroMode(enabled: true, child: TimelineScreen()),
        ),
      ),
      TickerMode(
        enabled: _index == 3,
        child: const RepaintBoundary(
          child: HeroMode(enabled: true, child: CommunityScreen()),
        ),
      ),
      TickerMode(
        enabled: _index == 4,
        child: const RepaintBoundary(
          child: HeroMode(enabled: true, child: ProfileScreen(isRootTab: true)),
        ),
      ),
    ];

    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final slotCount = _tabs.length;
    final pillAlignmentX = -1.0 + 2.0 * (_index / (slotCount - 1));

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness:
            c.isDark ? Brightness.light : Brightness.dark,
        statusBarBrightness: c.isDark ? Brightness.dark : Brightness.light,
        systemNavigationBarColor: Colors.transparent,
        systemNavigationBarIconBrightness:
            c.isDark ? Brightness.light : Brightness.dark,
      ),
      child: Scaffold(
        extendBody: true,
        backgroundColor: c.bg,
        body: Stack(
          children: [
            // Silky subtle tab cross-motion keeping IndexedStack state 100% alive
            FadeTransition(
              opacity: isReducedMotion
                  ? const AlwaysStoppedAnimation<double>(1.0)
                  : _tabOpacity,
              child: ScaleTransition(
                scale: isReducedMotion
                    ? const AlwaysStoppedAnimation<double>(1.0)
                    : _tabScale,
                child: IndexedStack(index: _index, children: pages),
              ),
            ),

            // Floating 10-second Undo bar right above the bottom dock
            ProgressUndoOverlay(
              bottomOffset: (bottomInset > 0 ? bottomInset + 6 : 14) + 74,
            ),

            // Floating Adaptive Dock Bottom Navigation Bar
            Positioned(
              left: 16,
              right: 16,
              bottom: bottomInset > 0 ? bottomInset + 6 : 14,
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 440),
                  child: RepaintBoundary(
                    child: KomaGlass(
                      radius: 28,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 6,
                      ),
                      child: Stack(
                        children: [
                          // Gliding active indicator pill adapting to surfaceStyle & motionLevel
                          Positioned.fill(
                            child: IgnorePointer(
                              child: AnimatedAlign(
                                alignment: Alignment(pillAlignmentX, 0),
                                duration: _motionDuration(260, motion),
                                curve: Curves.easeOutCubic,
                                child: FractionallySizedBox(
                                  widthFactor: 1 / slotCount,
                                  heightFactor: 1.0,
                                  child: Padding(
                                    padding:
                                        const EdgeInsets.symmetric(horizontal: 2),
                                    child: _LiquidGlassDockPill(c: c),
                                  ),
                                ),
                              ),
                            ),
                          ),
                          Row(
                            children: List.generate(slotCount, (i) {
                              final item = _tabs[i];
                              final active = i == _index;
                              final badge =
                                  i == 3 ? (unreadChats + unreadNotify) : 0;
                              return Expanded(
                                child: _FloatingDockButton(
                                  item: item,
                                  active: active,
                                  badgeCount: badge,
                                  onTap: () => _selectTab(i),
                                ),
                              );
                            }),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),

            // Delicate Mochi Opening Curtain (unmounts cleanly after fade-out)
            if (!_splashDismissed)
              IgnorePointer(
                ignoring: !_showSplash,
                child: AnimatedOpacity(
                  opacity: _showSplash ? 1.0 : 0.0,
                  duration: _motionDuration(420, motion),
                  curve: Curves.easeOutCubic,
                  onEnd: () {
                    if (!_showSplash && mounted) {
                      setState(() => _splashDismissed = true);
                    }
                  },
                  child: AnimatedScale(
                    scale: (_showSplash || isReducedMotion) ? 1.0 : 1.04,
                    duration: _motionDuration(420, motion),
                    curve: Curves.easeOutCubic,
                    child: Container(
                      color: c.bg,
                      alignment: Alignment.center,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const _PulsingSplashLogo(size: 62),
                          const SizedBox(height: 16),
                          Text(
                            '沐番 · MuBangumi',
                            style: Theme.of(context)
                                .textTheme
                                .titleLarge
                                ?.copyWith(
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 0.4,
                                ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            '把番组计划，折进掌心的一格光影',
                            style:
                                Theme.of(context).textTheme.bodySmall?.copyWith(
                                      color: c.inkMuted,
                                    ),
                          ),
                          const SizedBox(height: 22),
                          const MochiLoadingWidget(size: 74, compact: true),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _LiquidGlassDockPill extends StatelessWidget {
  final KomaColors c;

  const _LiquidGlassDockPill({required this.c});

  @override
  Widget build(BuildContext context) {
    final style = c.surfaceStyle;
    final glowTone = Color.lerp(c.accent, c.sakura, 0.25) ?? c.accent;
    final animDuration = Duration(
      milliseconds: (220 * c.motionLevel.scale).round(),
    );

    if (style == KomaSurfaceStyle.liquid) {
      return AnimatedContainer(
        duration: animDuration,
        curve: Curves.easeOutCubic,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(22),
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: c.isDark
                ? [
                    glowTone.withValues(alpha: 0.26),
                    glowTone.withValues(alpha: 0.12),
                  ]
                : [
                    Color.lerp(c.accentSoft, Colors.white, 0.42)!,
                    glowTone.withValues(alpha: 0.16),
                  ],
          ),
          border: Border.all(
            color: glowTone.withValues(alpha: c.isDark ? 0.38 : 0.32),
            width: 0.85,
          ),
          boxShadow: [
            BoxShadow(
              color: glowTone.withValues(alpha: c.isDark ? 0.24 : 0.18),
              blurRadius: 12,
              spreadRadius: -1,
              offset: const Offset(0, 2),
            ),
            if (!c.isDark)
              BoxShadow(
                color: Colors.white.withValues(alpha: 0.72),
                blurRadius: 4,
                offset: const Offset(0, -0.5),
              ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(21),
          child: Align(
            alignment: Alignment.topCenter,
            child: FractionallySizedBox(
              widthFactor: 0.82,
              heightFactor: 0.46,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(20),
                    bottom: Radius.circular(14),
                  ),
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Colors.white.withValues(alpha: c.isDark ? 0.16 : 0.62),
                      Colors.white.withValues(alpha: 0.0),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    // Calm, understated pill for Frosted (default), Mist, and Solid modes —
    // soft tinted sakura/accent fill with a whisper-thin border and zero glare.
    final fillColor = switch (style) {
      KomaSurfaceStyle.solid => Color.lerp(
          c.surfaceSubtle,
          glowTone,
          c.isDark ? 0.18 : 0.12,
        )!,
      KomaSurfaceStyle.mist => glowTone.withValues(
          alpha: c.isDark ? 0.14 : 0.10,
        ),
      KomaSurfaceStyle.frosted || KomaSurfaceStyle.liquid =>
        glowTone.withValues(alpha: c.isDark ? 0.17 : 0.12),
    };
    final borderColor = switch (style) {
      KomaSurfaceStyle.solid => glowTone.withValues(
          alpha: c.isDark ? 0.24 : 0.20,
        ),
      KomaSurfaceStyle.mist => glowTone.withValues(
          alpha: c.isDark ? 0.18 : 0.14,
        ),
      KomaSurfaceStyle.frosted || KomaSurfaceStyle.liquid =>
        glowTone.withValues(alpha: c.isDark ? 0.22 : 0.17),
    };

    return AnimatedContainer(
      duration: animDuration,
      curve: Curves.easeOutCubic,
      decoration: BoxDecoration(
        color: fillColor,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: borderColor, width: 0.7),
      ),
    );
  }
}

class _PulsingSplashLogo extends StatefulWidget {
  final double size;

  const _PulsingSplashLogo({required this.size});

  @override
  State<_PulsingSplashLogo> createState() => _PulsingSplashLogoState();
}

class _PulsingSplashLogoState extends State<_PulsingSplashLogo>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulseCtrl;
  late final CurvedAnimation _pulseCurve;
  late final Animation<double> _pulseScale;
  late final Animation<double> _haloScale;
  late final Animation<double> _haloOpacity;

  @override
  void initState() {
    super.initState();
    _pulseCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 980),
    )..repeat(reverse: true);
    _pulseCurve = CurvedAnimation(
      parent: _pulseCtrl,
      curve: Curves.easeInOutSine,
    );
    _pulseScale = Tween<double>(begin: 0.985, end: 1.045).animate(_pulseCurve);
    _haloScale = Tween<double>(begin: 0.94, end: 1.18).animate(_pulseCurve);
    _haloOpacity = Tween<double>(begin: 0.14, end: 0.30).animate(_pulseCurve);
  }

  @override
  void dispose() {
    _pulseCurve.dispose();
    _pulseCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    if (c.motionLevel == KomaMotionLevel.reduced) {
      return KomaLogo(size: widget.size);
    }
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0.80, end: 1.0),
      duration: Duration(milliseconds: (420 * c.motionLevel.scale).round()),
      curve: Curves.easeOutBack,
      builder: (context, entranceScale, child) {
        return Transform.scale(scale: entranceScale, child: child);
      },
      child: AnimatedBuilder(
        animation: _pulseCtrl,
        builder: (context, child) {
          return Stack(
            clipBehavior: Clip.none,
            alignment: Alignment.center,
            children: [
              Transform.scale(
                scale: _haloScale.value,
                child: Container(
                  width: widget.size * 1.38,
                  height: widget.size * 1.38,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: RadialGradient(
                      colors: [
                        c.sakura.withValues(alpha: _haloOpacity.value),
                        c.sakura.withValues(alpha: 0.0),
                      ],
                    ),
                  ),
                ),
              ),
              Transform.scale(
                scale: _pulseScale.value,
                child: child,
              ),
            ],
          );
        },
        child: KomaLogo(size: widget.size),
      ),
    );
  }
}

class _NavItem {
  final String label;
  final IconData icon;
  final IconData activeIcon;

  const _NavItem({
    required this.label,
    required this.icon,
    required this.activeIcon,
  });
}

class _FloatingDockButton extends StatelessWidget {
  final _NavItem item;
  final bool active;
  final int badgeCount;
  final VoidCallback onTap;

  const _FloatingDockButton({
    required this.item,
    required this.active,
    required this.badgeCount,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    final motion = c.motionLevel;
    final isReduced = motion == KomaMotionLevel.reduced;
    final scale = motion.scale;

    return KomaPressScale(
      onTap: onTap,
      scaleDown: isReduced ? 1.0 : 0.90,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Stack(
              clipBehavior: Clip.none,
              children: [
                AnimatedSlide(
                  offset: (active && !isReduced)
                      ? const Offset(0, -0.04)
                      : Offset.zero,
                  duration: Duration(milliseconds: (240 * scale).round()),
                  curve: Curves.easeOutCubic,
                  child: AnimatedScale(
                    scale: (active && !isReduced) ? 1.10 : 1.0,
                    duration: Duration(milliseconds: (260 * scale).round()),
                    curve: isReduced ? Curves.easeOut : Curves.easeOutBack,
                    child: AnimatedSwitcher(
                      duration: Duration(milliseconds: (180 * scale).round()),
                      switchInCurve: Curves.easeOutCubic,
                      switchOutCurve: Curves.easeInCubic,
                      transitionBuilder: (child, anim) => isReduced
                          ? FadeTransition(opacity: anim, child: child)
                          : FadeTransition(
                              opacity: anim,
                              child: ScaleTransition(
                                scale: Tween<double>(begin: 0.88, end: 1.0)
                                    .animate(anim),
                                child: child,
                              ),
                            ),
                      child: Icon(
                        active ? item.activeIcon : item.icon,
                        key: ValueKey(active),
                        size: 21,
                        color: active ? c.accentDeep : c.inkSecondary,
                      ),
                    ),
                  ),
                ),
                if (badgeCount > 0)
                  Positioned(
                    right: -6,
                    top: -3,
                    child: Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        color: c.accent,
                        shape: BoxShape.circle,
                        border: Border.all(color: c.surface, width: 1.4),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 2.5),
            AnimatedDefaultTextStyle(
              duration: Duration(milliseconds: (220 * scale).round()),
              curve: Curves.easeOutCubic,
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                color: active ? c.accentDeep : c.inkMuted,
                height: 1.1,
              ),
              child: Text(item.label),
            ),
          ],
        ),
      ),
    );
  }
}
