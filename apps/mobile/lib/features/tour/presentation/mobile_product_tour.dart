import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../../../../core/security/token_storage.dart';

/// Central registry of target keys used to anchor interactive tour spotlight cutouts.
class TourTargetRegistry {
  static final GlobalKey profileHeaderKey = GlobalKey(
    debugLabel: 'tour_profile_header',
  );
  static final GlobalKey searchButtonKey = GlobalKey(
    debugLabel: 'tour_search_button',
  );
  static final GlobalKey statusFilterKey = GlobalKey(
    debugLabel: 'tour_status_filter',
  );
  static final GlobalKey firstTaskCardKey = GlobalKey(
    debugLabel: 'tour_first_task_card',
  );
  static final GlobalKey navigationDockKey = GlobalKey(
    debugLabel: 'tour_navigation_dock',
  );
}

/// A single step in the mobile interactive walkthrough. A step with no
/// [targetKey] is a centred card, such as the welcome.
class TourStep {
  final GlobalKey? targetKey;
  final String title;
  final String description;

  const TourStep({
    this.targetKey,
    required this.title,
    required this.description,
  });
}

/// The role a tour is written for, picked from the role code the way the web
/// picks a home, so both apps greet a person the same way.
enum TourRole { engineer, qc, manager, director, finance, admin, viewer }

/// Interactive guided tour, written per role. Each role hears only about the
/// work it does: an engineer about work orders and QC, never about paying
/// requests; finance about payments, never about checklists.
class MobileProductTour {
  /// Bump when the tours change enough that everyone should see them again.
  static const int version = 2;

  /// What "already seen" is remembered under: one record per role and version.
  static String seenScope(String? roleCode) => '${roleFor(roleCode).name}_v$version';

  /// Takes the role code (`FIELD_ENGINEER`) or its display name ("Field Engineer").
  static TourRole roleFor(String? roleCode) {
    switch ((roleCode ?? '').trim().toUpperCase().replaceAll(RegExp(r'[\s-]+'), '_')) {
      case 'SUPER_ADMIN':
      case 'SUPER_ADMINISTRATOR':
        return TourRole.admin;
      case 'PROJECT_MANAGER':
        return TourRole.manager;
      case 'PROJECT_DIRECTOR':
        return TourRole.director;
      case 'QC_MANAGER':
        return TourRole.qc;
      case 'FINANCE':
        return TourRole.finance;
      case 'FIELD_ENGINEER':
        return TourRole.engineer;
      default:
        // VIEWER and anything unrecognised get the read-only tour.
        return TourRole.viewer;
    }
  }

  /// How the role is named on the tour card.
  static String labelFor(TourRole role) => switch (role) {
        TourRole.engineer => 'Field engineer',
        TourRole.qc => 'QC manager',
        TourRole.manager => 'Project manager',
        TourRole.director => 'Project director',
        TourRole.finance => 'Finance',
        TourRole.admin => 'Administrator',
        TourRole.viewer => 'Viewer',
      };

  /// The steps for [roleCode]. [showsFinance] says whether the Finance tab is
  /// on this person's dock, so the tour never points them at a tab they lack.
  static List<TourStep> getStepsForRole(String? roleCode, {bool showsFinance = false}) {
    final search = TourStep(
      targetKey: TourTargetRegistry.searchButtonKey,
      title: 'Search',
      description: 'Find a work order by its title or site code.',
    );

    switch (roleFor(roleCode)) {
      case TourRole.engineer:
        return [
          const TourStep(
            title: 'Welcome to Axiom',
            description:
                'You carry out the work orders assigned to you: fill in the checklist on site, add photos, and submit it for QC review.',
          ),
          TourStep(
            targetKey: TourTargetRegistry.firstTaskCardKey,
            title: 'Your work orders',
            description:
                'Tap one to open its checklist. Answer each item, take the photos it asks for, then submit it for review.',
          ),
          TourStep(
            targetKey: TourTargetRegistry.statusFilterKey,
            title: 'Filter by status',
            description:
                'Rework shows what QC sent back to fix. Reviewing is waiting for QC, and Completed has passed.',
          ),
          search,
          TourStep(
            targetKey: TourTargetRegistry.navigationDockKey,
            title: 'Getting around',
            description:
                'Tasks is your work, Projects lists the sites you work on, and Profile holds your account.',
          ),
        ];

      case TourRole.qc:
        return [
          const TourStep(
            title: 'Welcome to Axiom',
            description:
                'You own quality: the work orders engineers submit come to you to approve or return for rework.',
          ),
          TourStep(
            targetKey: TourTargetRegistry.statusFilterKey,
            title: 'Waiting for you',
            description:
                'Choose Reviewing to see the work orders engineers have submitted. You approve or return them in the Axiom web app.',
          ),
          TourStep(
            targetKey: TourTargetRegistry.firstTaskCardKey,
            title: 'Work orders',
            description: 'Open one to see the checklist answers and photos the engineer sent.',
          ),
          search,
        ];

      case TourRole.manager:
        return [
          const TourStep(
            title: 'Welcome to Axiom',
            description:
                'You run your projects: work orders for your engineers, QC approval, and the first approval on money requested for your projects.',
          ),
          TourStep(
            targetKey: TourTargetRegistry.statusFilterKey,
            title: 'Your projects\' work',
            description:
                'Follow work orders by status. Rework was sent back to the engineer; Reviewing is waiting for QC approval.',
          ),
          TourStep(
            targetKey: TourTargetRegistry.firstTaskCardKey,
            title: 'Work orders',
            description: 'Open one to see its checklist, photos and who it is assigned to.',
          ),
          if (showsFinance)
            TourStep(
              targetKey: TourTargetRegistry.navigationDockKey,
              title: 'Finance approvals',
              description:
                  'The Finance tab holds the advances and reimbursements on your projects that need your approval.',
            ),
        ];

      case TourRole.director:
        return [
          const TourStep(
            title: 'Welcome to Axiom',
            description:
                'You oversee your projects and give the second approval on money requested for them. The rest is here for you to follow.',
          ),
          if (showsFinance)
            TourStep(
              targetKey: TourTargetRegistry.navigationDockKey,
              title: 'Finance approvals',
              description:
                  'The Finance tab holds the requests your project managers approved that now need yours.',
            ),
          TourStep(
            targetKey: TourTargetRegistry.statusFilterKey,
            title: 'Work on your projects',
            description: 'Follow work orders by status, from not started to completed.',
          ),
        ];

      case TourRole.finance:
        return [
          const TourStep(
            title: 'Welcome to Axiom',
            description:
                'You pay the requests that have been approved and record the cash people return from their advances.',
          ),
          if (showsFinance)
            TourStep(
              targetKey: TourTargetRegistry.navigationDockKey,
              title: 'Finance',
              description:
                  'The Finance tab holds the approved requests waiting for payment and the advances still out.',
            ),
        ];

      case TourRole.admin:
        return [
          const TourStep(
            title: 'Welcome to Axiom',
            description:
                'You look after people, roles and project access. That is done in the Axiom web app; here you can follow the work.',
          ),
          TourStep(
            targetKey: TourTargetRegistry.statusFilterKey,
            title: 'Work orders',
            description: 'Every work order, by status, from not started to completed.',
          ),
          search,
        ];

      case TourRole.viewer:
        return [
          const TourStep(
            title: 'Welcome to Axiom',
            description:
                'You can follow the projects shared with you. Nothing here asks you to approve or change anything.',
          ),
          TourStep(
            targetKey: TourTargetRegistry.statusFilterKey,
            title: 'Work orders',
            description: 'The work on those projects, by status, from not started to completed.',
          ),
          TourStep(
            targetKey: TourTargetRegistry.navigationDockKey,
            title: 'Getting around',
            description: 'Tasks and Projects show the work and sites shared with you.',
          ),
        ];
    }
  }

  /// Checks if the user has already seen the tour; if not, marks as seen and launches it.
  ///
  /// Seen is remembered per role, so someone who signs in on the same phone
  /// with another role is shown that role's tour.
  static Future<void> checkAndStart(
    BuildContext context, {
    String? role,
    bool showsFinance = false,
  }) async {
    final storage = TokenStorage();
    final scope = seenScope(role);
    final hasSeen = await storage.hasSeenProductTour(scope: scope);
    if (hasSeen || !context.mounted) return;

    await storage.markProductTourAsSeen(scope: scope);
    if (context.mounted) {
      await show(context, role: role, showsFinance: showsFinance);
    }
  }

  /// Explicitly opens the interactive guided tour overlay matching Image 3 design.
  static Future<void> show(BuildContext context, {String? role, bool showsFinance = false}) {
    return showGeneralDialog<void>(
      context: context,
      barrierDismissible: false,
      barrierColor: Colors.transparent,
      pageBuilder: (dialogContext, animation, secondaryAnimation) {
        return _TourOverlay(role: role, showsFinance: showsFinance);
      },
    );
  }
}

class _TourOverlay extends StatefulWidget {
  final String? role;
  final bool showsFinance;

  const _TourOverlay({this.role, this.showsFinance = false});

  @override
  State<_TourOverlay> createState() => _TourOverlayState();
}

class _TourOverlayState extends State<_TourOverlay>
    with SingleTickerProviderStateMixin {
  /// The step on show; null until the first build picks the first one.
  TourStep? _current;
  late final AnimationController _pulseController;
  late final List<TourStep> _all;
  late final String _label;

  @override
  void initState() {
    super.initState();
    _label = MobileProductTour.labelFor(MobileProductTour.roleFor(widget.role));
    _all = MobileProductTour.getStepsForRole(widget.role, showsFinance: widget.showsFinance);
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _pulseController.dispose();
    super.dispose();
  }

  Rect? _getTargetRect(GlobalKey? key) {
    if (key == null) return null;
    final renderBox = key.currentContext?.findRenderObject() as RenderBox?;
    if (renderBox == null || !renderBox.attached) return null;
    final offset = renderBox.localToGlobal(Offset.zero);
    final size = renderBox.size;
    if (size.width <= 0 || size.height <= 0) return null;
    return offset & size;
  }

  /// The steps with something to point at right now. A step whose target is
  /// not on screen (no work orders yet, so no first card) is left out rather
  /// than shown pointing at nothing. Worked out as the tour goes, because the
  /// list may still be loading when the tour opens.
  List<TourStep> get _steps =>
      _all.where((step) => step.targetKey == null || _getTargetRect(step.targetKey) != null).toList();

  int get _currentStep {
    final i = _current == null ? -1 : _steps.indexOf(_current!);
    return i < 0 ? 0 : i;
  }

  void _next() {
    final steps = _steps;
    final i = _currentStep;
    if (i < steps.length - 1) {
      setState(() => _current = steps[i + 1]);
    } else {
      _dismiss();
    }
  }

  void _previous() {
    final steps = _steps;
    final i = _currentStep;
    if (i > 0) {
      setState(() => _current = steps[i - 1]);
    }
  }

  void _dismiss() {
    if (Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final steps = _steps;
    if (steps.isEmpty) return const SizedBox.shrink();

    final step = steps[_currentStep];
    final screenSize = MediaQuery.of(context).size;
    final padding = MediaQuery.of(context).padding;
    final rawTargetRect = _getTargetRect(step.targetKey);

    // Padding inflation around target
    final targetRect = rawTargetRect?.inflate(6.0);

    // Determine tooltip positioning: above or below target
    final bool placeBelow;
    if (targetRect != null) {
      final spaceBelow = screenSize.height - targetRect.bottom;
      final spaceAbove = targetRect.top;
      placeBelow = spaceBelow >= 220 || spaceBelow >= spaceAbove;
    } else {
      placeBelow = true;
    }

    return Material(
      color: Colors.transparent,
      child: Stack(
        fit: StackFit.expand,
        children: [
          // 1. Darkened Spotlight Cutout Canvas
          AnimatedBuilder(
            animation: _pulseController,
            builder: (context, _) {
              return CustomPaint(
                size: screenSize,
                painter: _SpotlightPainter(
                  targetRect: targetRect,
                  pulseValue: _pulseController.value,
                ),
              );
            },
          ),

          // 2. Barrier tap to prevent clicks underneath
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTap: () {},
            ),
          ),

          // 3. Floating Tooltip Popover Card (Matches Image 3)
          _buildPopoverCard(
            context: context,
            step: step,
            screenSize: screenSize,
            safePadding: padding,
            targetRect: targetRect,
            placeBelow: placeBelow,
          ),
        ],
      ),
    );
  }

  Widget _buildPopoverCard({
    required BuildContext context,
    required TourStep step,
    required Size screenSize,
    required EdgeInsets safePadding,
    required Rect? targetRect,
    required bool placeBelow,
  }) {
    const cardHorizontalMargin = 20.0;
    final cardWidth = screenSize.width - (cardHorizontalMargin * 2);

    double? top;
    double? bottom;

    if (targetRect != null) {
      if (placeBelow) {
        top = math.min(
          targetRect.bottom + 12.0,
          screenSize.height - safePadding.bottom - 220.0,
        );
      } else {
        bottom = math.min(
          (screenSize.height - targetRect.top) + 12.0,
          screenSize.height - safePadding.top - 220.0,
        );
      }
    } else {
      // Centered fallback if target is not currently laid out
      top = (screenSize.height - 200.0) / 2.0;
    }

    final isFirst = _currentStep == 0;
    final isLast = _currentStep == _steps.length - 1;
    final total = _steps.length;

    // Calculate pointer arrow horizontal offset
    double arrowLeft = 32.0;
    if (targetRect != null) {
      arrowLeft = (targetRect.center.dx - cardHorizontalMargin - 8.0).clamp(
        20.0,
        cardWidth - 36.0,
      );
    }

    return Positioned(
      left: cardHorizontalMargin,
      right: cardHorizontalMargin,
      top: top,
      bottom: bottom,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Arrow pointing UP towards target when placeBelow is true
          if (targetRect != null && placeBelow)
            Padding(
              padding: EdgeInsets.only(left: arrowLeft),
              child: CustomPaint(
                size: const Size(16, 9),
                painter: _TrianglePainter(isPointingUp: true),
              ),
            ),

          // Compact Pure White Card (Exact Image 3 Spec)
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 220),
            child: Container(
              key: ValueKey<String>(step.title),
              width: cardWidth,
              padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: const Color(0xFFE2E8F0), width: 1),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.18),
                    blurRadius: 28,
                    offset: const Offset(0, 10),
                  ),
                ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Header Row: Royal Blue Title + Circular Close (X)
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _label.toUpperCase(),
                              style: const TextStyle(
                                color: Color(0xFF64748B),
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                letterSpacing: 0.66,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              step.title,
                              style: const TextStyle(
                                color: Color(0xFF0F172A),
                                fontSize: 15.5,
                                fontWeight: FontWeight.w700,
                                letterSpacing: -0.2,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      // Circular (X) Button
                      InkWell(
                        onTap: _dismiss,
                        borderRadius: BorderRadius.circular(12),
                        child: Container(
                          width: 22,
                          height: 22,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: const Color(0xFFCBD5E1),
                              width: 1.2,
                            ),
                          ),
                          child: const Center(
                            child: Icon(
                              Icons.close_rounded,
                              size: 13,
                              color: Color(0xFF64748B),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 9),

                  // Description Text
                  Text(
                    step.description,
                    style: const TextStyle(
                      color: Color(0xFF475569),
                      fontSize: 13,
                      height: 1.45,
                    ),
                  ),
                  const SizedBox(height: 16),

                  // Footer: Outlined Button (End Tour / Previous) + Step Indicator (1/5) + Solid Blue Button (Next / Finish)
                  Row(
                    children: [
                      // Left Button
                      OutlinedButton(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: const Color(0xFF334155),
                          side: const BorderSide(color: Color(0xFFCBD5E1)),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 7,
                          ),
                          shape: const StadiumBorder(),
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        onPressed: isFirst ? _dismiss : _previous,
                        child: Text(
                          isFirst ? 'Skip tour' : 'Back',
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),

                      // Center Step Count (e.g. 1/5)
                      Expanded(
                        child: Center(
                          child: Text(
                            '${_currentStep + 1} of $total',
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              color: Color(0xFF64748B),
                            ),
                          ),
                        ),
                      ),

                      // Right Solid Blue Button
                      ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF2563EB),
                          foregroundColor: Colors.white,
                          elevation: 0,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 20,
                            vertical: 7,
                          ),
                          shape: const StadiumBorder(),
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        onPressed: _next,
                        child: Text(
                          isLast ? 'Done' : 'Next',
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),

          // Arrow pointing DOWN towards target when placeBelow is false
          if (targetRect != null && !placeBelow)
            Padding(
              padding: EdgeInsets.only(left: arrowLeft),
              child: CustomPaint(
                size: const Size(16, 9),
                painter: _TrianglePainter(isPointingUp: false),
              ),
            ),
        ],
      ),
    );
  }
}

/// Draws the crisp triangular arrow caret pointing at the target element.
class _TrianglePainter extends CustomPainter {
  final bool isPointingUp;

  _TrianglePainter({required this.isPointingUp});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.fill;

    final borderPaint = Paint()
      ..color = const Color(0xFFE2E8F0)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0;

    final path = Path();
    if (isPointingUp) {
      path.moveTo(0, size.height);
      path.lineTo(size.width / 2, 0);
      path.lineTo(size.width, size.height);
      path.close();
    } else {
      path.moveTo(0, 0);
      path.lineTo(size.width / 2, size.height);
      path.lineTo(size.width, 0);
      path.close();
    }

    canvas.drawPath(path, paint);
    canvas.drawPath(path, borderPaint);
  }

  @override
  bool shouldRepaint(covariant _TrianglePainter oldDelegate) =>
      oldDelegate.isPointingUp != isPointingUp;
}

/// Custom painter rendering the darkened backdrop with rounded cutout and pulsing halo.
class _SpotlightPainter extends CustomPainter {
  final Rect? targetRect;
  final double pulseValue;

  _SpotlightPainter({required this.targetRect, required this.pulseValue});

  @override
  void paint(Canvas canvas, Size size) {
    // 1. Darkened Barrier Background
    final fullScreenPath = Path()
      ..addRect(Rect.fromLTWH(0, 0, size.width, size.height));

    if (targetRect == null) {
      // Dark barrier without cutout when target is not available
      canvas.drawPath(
        fullScreenPath,
        Paint()..color = const Color(0x990F172A), // ~60% opacity deep slate
      );
      return;
    }

    final cutoutRRect = RRect.fromRectAndRadius(
      targetRect!,
      const Radius.circular(14.0),
    );
    final cutoutPath = Path()..addRRect(cutoutRRect);

    // Compute inverted mask difference so target element shines through
    final barrierPath = Path.combine(
      PathOperation.difference,
      fullScreenPath,
      cutoutPath,
    );

    canvas.drawPath(barrierPath, Paint()..color = const Color(0x990F172A));

    // 2. Animated Pulsing Halo Ring
    final haloInflation = 3.0 + (pulseValue * 6.0);
    final haloOpacity = (1.0 - pulseValue).clamp(0.0, 1.0) * 0.7;
    final haloRRect = RRect.fromRectAndRadius(
      targetRect!.inflate(haloInflation),
      Radius.circular(14.0 + haloInflation),
    );

    final haloPaint = Paint()
      ..color = const Color(0xFF3B82F6).withValues(alpha: haloOpacity)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5;

    canvas.drawRRect(haloRRect, haloPaint);

    // 3. Crisp Inner Focus Border
    final borderPaint = Paint()
      ..color = const Color(0xFF2563EB)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0;

    canvas.drawRRect(cutoutRRect, borderPaint);
  }

  @override
  bool shouldRepaint(covariant _SpotlightPainter oldDelegate) {
    return oldDelegate.targetRect != targetRect ||
        oldDelegate.pulseValue != pulseValue;
  }
}
