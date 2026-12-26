
import 'package:material_ui/material_ui.dart';

import '../data/workspace.dart';

part 'atmosphere.dart';

/// Follows the sky: false by day, true after dark. Every color below reads it.
bool darkMode = false;

Color tone(int light, int dark) => Color(darkMode ? dark : light);

Color get ink => tone(0xFF1A1A1C, 0xFFF3F3F5);
Color get onInk => tone(0xFFFFFFFF, 0xFF141416);
Color get muted => tone(0xFF555961, 0xFFB4B8C2);
Color get dim => tone(0xFF666B73, 0xFF9298A4);
Color get iris => tone(0xFF303237, 0xFFDCDEE4);
Color get mint => tone(0xFF00785B, 0xFF5FD3AC);
Color get amber => tone(0xFF965109, 0xFFF0B36B);
Color get coral => tone(0xFFB72C3D, 0xFFFF8A94);
Color get night => tone(0xFFF6F6F7, 0xFF111214);
Color get shade => tone(0xFFFFFFFF, 0xFF1B1C20);
Color get glass => tone(0xB3F4F6F8, 0x8A1A2130);
Color get glassStrong => tone(0xE0FAFBFC, 0xB81E2533);
Color get glassTile => tone(0x94FFFFFF, 0x17FFFFFF);
Color get glassEdge => tone(0x66FFFFFF, 0x1FFFFFFF);
Color get line => tone(0x18171B22, 0x1FFFFFFF);
Color get studioBg => tone(0xFFFFFFFF, 0xFF121316);
Color get studioRail => tone(0xFFF8F8F9, 0xFF17181B);
Color get studioCard => tone(0xFFF2F2F4, 0xFF232428);
Color get studioLine => tone(0x12191B1F, 0x17FFFFFF);
Color get studioRaised => tone(0xFFFFFFFF, 0xFF1F2024);
Color get studioSelected => tone(0xFFFFFFFF, 0xFF292B30);
Color get studioHover => tone(0x0F191B1F, 0x14FFFFFF);
const accents = [
  0xFF8861EC,
  0xFF3099FB,
  0xFF13BE75,
  0xFF06B9B6,
  0xFFF750A7,
  0xFFFF4259,
  0xFF5F6BEB,
];

TextStyle get small => TextStyle(
  fontSize: 14,
  letterSpacing: -0.25,
  color: muted,
  height: 1.36,
);
TextStyle get caption => TextStyle(
  fontSize: 12.5,
  letterSpacing: -0.15,
  color: dim,
  height: 1.3,
);
TextStyle get label => TextStyle(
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

Widget statusBadge(String text, {Color? color, IconData? icon}) {
  final tint = color ?? muted;
  return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: tint.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(99),
        border: Border.all(color: tint.withValues(alpha: 0.12)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 12, color: tint),
            const SizedBox(width: 5),
          ] else ...[
            Container(
              width: 6,
              height: 6,
              decoration: BoxDecoration(color: tint, shape: BoxShape.circle),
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
                color: tint,
                height: 1.1,
              ),
            ),
          ),
        ],
      ),
    );
}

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
    backgroundColor: fill ? glassTile : null,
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
            : Icon(Icons.chevron_right_rounded, size: 18, color: dim)),
  ),
);

Widget pane(
  Widget child, {
  EdgeInsets? padding,
  Color? color,
  double radius = 24,
  Color? borderColor,
}) => Container(
  padding: padding ?? const EdgeInsets.all(16),
  decoration: BoxDecoration(
    color: color ?? glass,
    borderRadius: BorderRadius.circular(radius),
    border: Border.all(
      color: color == null || color == glass || color == glassStrong
          ? glassEdge
          : borderColor ?? line,
    ),
    boxShadow: const [
      BoxShadow(color: Color(0x12142537), blurRadius: 24, offset: Offset(0, 8)),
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
            backgroundColor: tone(0x16000000, 0x24FFFFFF),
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
    color: lightSurface ? glassStrong : studioCard,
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
            color: line,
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
  final Color? stateColor;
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
    this.stateColor,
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
                  color: active ? line : Colors.transparent,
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
