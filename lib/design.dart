import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import 'workspace.dart';

part 'atmosphere.dart';

const ink = Color(0xFF1C1C1E);
const muted = Color(0xFF555961);
const dim = Color(0xFF666B73);
const iris = Color(0xFF303237);
const mint = Color(0xFF00785B);
const amber = Color(0xFF965109);
const coral = Color(0xFFB72C3D);
const night = Color(0xFFF6F6F7);
const shade = Color(0xFFFFFFFF);
const glass = Color(0xBDFDFDFE);
const glassStrong = Color(0xD8FFFFFF);
const line = Color(0x20171B22);
const studioBg = Color(0xFFFFFFFF);
const studioRail = Color(0xFFF9F9FA);
const studioCard = Color(0xFFF2F2F4);
const studioLine = Color(0x17191B1F);
const studioRaised = Color(0xFFFFFFFF);
const studioSelected = Color(0xFFFFFFFF);
const studioHover = Color(0x0F191B1F);
const accents = [
  0xFF8861EC,
  0xFF3099FB,
  0xFF13BE75,
  0xFF06B9B6,
  0xFFF750A7,
  0xFFFF4259,
  0xFF5F6BEB,
];

const small = TextStyle(
  fontSize: 14,
  letterSpacing: -0.25,
  color: muted,
  height: 1.36,
);
const caption = TextStyle(
  fontSize: 12.5,
  letterSpacing: -0.15,
  color: dim,
  height: 1.3,
);
const label = TextStyle(
  fontSize: 15.5,
  fontWeight: FontWeight.w600,
  letterSpacing: -0.25,
  color: ink,
);
const gap = SizedBox(height: 12);
const gapLg = SizedBox(height: 18);

Widget symbol(int i, {double size = 40}) => CustomPaint(
  size: Size.square(size),
  painter: _AgentMark(i.clamp(0, accents.length - 1)),
);

Widget statusBadge(String text, {Color color = muted, IconData? icon}) =>
    Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(99),
        border: Border.all(color: color.withValues(alpha: 0.12)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 12, color: color),
            const SizedBox(width: 5),
          ] else ...[
            Container(
              width: 6,
              height: 6,
              decoration: BoxDecoration(color: color, shape: BoxShape.circle),
            ),
            const SizedBox(width: 5),
          ],
          Flexible(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: color,
                height: 1.1,
              ),
            ),
          ),
        ],
      ),
    );

Widget action(
  IconData icon,
  String hint,
  VoidCallback? tap, {
  Color? color,
  bool fill = false,
  double size = 40,
}) => IconButton(
  tooltip: hint,
  onPressed: tap,
  style: IconButton.styleFrom(
    backgroundColor: fill ? const Color(0xB3FFFFFF) : null,
    foregroundColor: color ?? ink,
    minimumSize: Size(size, size),
  ),
  icon: Icon(icon, size: 20),
);

Widget tile(
  String title,
  String subtitle,
  IconData icon,
  VoidCallback? tap, {
  Color? iconColor,
  Widget? trailing,
}) => Material(
  type: MaterialType.transparency,
  child: ListTile(
    dense: true,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
    contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
    leading: Icon(icon, color: iconColor ?? iris, size: 20),
    onTap: tap,
    title: Text(
      title,
      style: label.copyWith(fontSize: 14.5),
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
    ),
    subtitle: subtitle.isEmpty
        ? null
        : Text(
            subtitle,
            style: small.copyWith(fontSize: 12),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
    trailing:
        trailing ??
        (tap == null
            ? null
            : const Icon(Icons.chevron_right_rounded, size: 18, color: dim)),
  ),
);

Widget pane(
  Widget child, {
  EdgeInsets? padding,
  Color color = glass,
  double radius = 24,
  Color borderColor = line,
}) => Container(
  padding: padding ?? const EdgeInsets.all(16),
  decoration: BoxDecoration(
    color: color,
    borderRadius: BorderRadius.circular(radius),
    border: Border.all(
      color: color == glass || color == glassStrong
          ? const Color(0x5AFFFFFF)
          : borderColor,
    ),
    boxShadow: const [
      BoxShadow(color: Color(0x06000000), blurRadius: 20, offset: Offset(0, 8)),
    ],
  ),
  child: Material(type: MaterialType.transparency, child: child),
);

Widget bar(Data p) {
  final n = Workspace.progress(p);
  return Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      if (n != null) ...[
        const SizedBox(height: 8),
        ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: LinearProgressIndicator(
            value: n / 100,
            color: iris,
            backgroundColor: const Color(0x16000000),
            minHeight: 5,
          ),
        ),
        const SizedBox(height: 5),
      ],
      Text(
        Workspace.status(p).replaceFirst(RegExp(r'^\d+% complete · '), ''),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: small.copyWith(fontSize: 12.5),
      ),
    ],
  );
}

class Sky extends CustomPainter {
  const Sky();
  @override
  void paint(Canvas c, Size size) => const AmbientSky('night').paint(c, size);
  @override
  bool shouldRepaint(Sky oldDelegate) => false;
}

class DaySky extends CustomPainter {
  const DaySky();
  @override
  void paint(Canvas c, Size size) => const AmbientSky('morning').paint(c, size);
  @override
  bool shouldRepaint(DaySky oldDelegate) => false;
}

/// Clickable dark/frosted inline card matching `ref-1280-chat.png` and
/// `ref-1280-project.png` (for projects, drafts, specialist handoffs, and files).
Widget inlineActionCard({
  required IconData icon,
  required String title,
  required String subtitle,
  required VoidCallback onTap,
  bool lightSurface = false,
  Color? accent,
}) => Padding(
  padding: const EdgeInsets.only(top: 7),
  child: Material(
    color: lightSurface ? const Color(0xEAFFFFFF) : const Color(0xFFF7F7F8),
    borderRadius: BorderRadius.circular(16),
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Container(
        constraints: const BoxConstraints(minWidth: 220, maxWidth: 340),
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: lightSurface ? const Color(0x1F141824) : line,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(
                color: (accent ?? iris).withValues(
                  alpha: lightSurface ? 0.16 : 0.18,
                ),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(
                icon,
                size: 17,
                color: lightSurface ? ink : (accent ?? iris),
              ),
            ),
            const SizedBox(width: 10),
            Flexible(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: ink,
                    ),
                  ),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      color: lightSurface ? const Color(0xFF606168) : muted,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Icon(
              Icons.chevron_right_rounded,
              size: 18,
              color: lightSurface ? const Color(0xFF606B82) : dim,
            ),
          ],
        ),
      ),
    ),
  ),
);

class AgentBadge extends StatelessWidget {
  final int index;
  final String preview;
  final String? time;
  final String? stateLabel;
  final Color stateColor;
  final bool active;
  final VoidCallback tap;

  const AgentBadge({
    super.key,
    required this.index,
    required this.preview,
    required this.active,
    required this.tap,
    this.time,
    this.stateLabel,
    this.stateColor = muted,
  });

  @override
  Widget build(BuildContext context) {
    final role = duties[index.clamp(0, duties.length - 1)];
    final update = preview.trim();
    final showUpdate = update.isNotEmpty && update != role;
    return Semantics(
      selected: active,
      button: true,
      label: '${roles[index]}, $role${stateLabel != null ? ", $stateLabel" : ""}',
      child: Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Material(
          color: active ? studioSelected : Colors.transparent,
          elevation: 0,
          borderRadius: BorderRadius.circular(16),
          child: InkWell(
            onTap: tap,
            borderRadius: BorderRadius.circular(16),
            hoverColor: studioHover,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 160),
              padding: const EdgeInsets.fromLTRB(10, 9, 11, 9),
              decoration: BoxDecoration(
                color: active ? studioSelected : Colors.transparent,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: active ? const Color(0x1F191B1F) : Colors.transparent,
                ),
                boxShadow: active
                    ? const [
                        BoxShadow(
                          color: Color(0x0A000000),
                          blurRadius: 14,
                          offset: Offset(0, 4),
                        ),
                      ]
                    : null,
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  symbol(index, size: 36),
                  const SizedBox(width: 11),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                roles[index],
                                style: label.copyWith(
                                  fontSize: 14.5,
                                  letterSpacing: -0.3,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            if (time != null && time!.isNotEmpty)
                              Text(
                                time!,
                                style: caption.copyWith(fontSize: 11),
                              ),
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          role,
                          style: caption.copyWith(
                            fontSize: 12,
                            height: 1.3,
                            color: muted,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        if (showUpdate) ...[
                          const SizedBox(height: 2),
                          Text(
                            update,
                            style: small.copyWith(fontSize: 12, color: dim),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                        if (stateLabel != null && stateLabel!.isNotEmpty) ...[
                          const SizedBox(height: 6),
                          statusBadge(stateLabel!, color: stateColor),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
