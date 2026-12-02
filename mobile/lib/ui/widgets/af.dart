import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/cupertino.dart' show CupertinoSwitch;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/config.dart';
import '../theme.dart';

/// «Apple Fitness» building blocks: pure black screens, dense graphite cards, the Exercise accent, activity rings
/// and iOS Settings style lists. No glass, blur or gradients on cards (exceptions: the avatar, the card of the
/// nearest workout and the floating tab bar).

/// Plain black screen background (kept as a widget so every screen has one place to change it).
class AfBackground extends StatelessWidget {
  const AfBackground({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => ColoredBox(color: AF.bg, child: child);
}

/// Shrinks its child to 0.97 while pressed.
class PressScale extends StatefulWidget {
  const PressScale({super.key, required this.child, this.enabled = true});
  final Widget child;
  final bool enabled;

  @override
  State<PressScale> createState() => _PressScaleState();
}

class _PressScaleState extends State<PressScale> {
  bool _down = false;

  void _set(bool down) {
    if (widget.enabled && down != _down) setState(() => _down = down);
  }

  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: (_) => _set(true),
    onPointerUp: (_) => _set(false),
    onPointerCancel: (_) => _set(false),
    child: AnimatedScale(
      scale: _down ? 0.97 : 1,
      duration: const Duration(milliseconds: 120),
      curve: Curves.easeOut,
      child: widget.child,
    ),
  );
}

/// Graphite card without a border; with [onTap] it darkens and shrinks slightly while pressed.
class AfCard extends StatelessWidget {
  const AfCard({
    super.key,
    required this.child,
    this.radius = AF.radiusCard,
    this.padding = const EdgeInsets.all(16),
    this.onTap,
    this.color = AF.card,
    this.borderColor,
    this.borderWidth = 1,
    this.gradient,
  });
  final Widget child;
  final double radius;
  final EdgeInsetsGeometry padding;
  final VoidCallback? onTap;
  final Color color;

  /// Outline for a highlighted card (e.g. the selected plan: 1.5 px Exercise).
  final Color? borderColor;
  final double borderWidth;

  /// Only for the card of the nearest workout.
  final Gradient? gradient;

  @override
  Widget build(BuildContext context) {
    final shape = BorderRadius.circular(radius);
    final card = DecoratedBox(
      decoration: BoxDecoration(
        color: gradient == null ? color : null,
        gradient: gradient,
        borderRadius: shape,
        border: borderColor == null ? null : Border.all(color: borderColor!, width: borderWidth),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          borderRadius: shape,
          child: Padding(padding: padding, child: child),
        ),
      ),
    );
    return onTap == null ? card : PressScale(child: card);
  }
}

/// Over-title in capitals (date or context) and a 34 bold large title; on the right an optional round button or
/// avatar.
class LargeTitleHeader extends StatelessWidget {
  const LargeTitleHeader({super.key, this.overline, required this.title, this.trailing});
  final String? overline;
  final String title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(AF.side, 8, AF.side, 16),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (overline != null) ...[
                Text(overline!.toUpperCase(), style: AF.overline, maxLines: 1, overflow: TextOverflow.ellipsis),
                const SizedBox(height: 2),
              ],
              Semantics(
                header: true,
                child: Text(title, style: AF.largeTitle, maxLines: 1, overflow: TextOverflow.ellipsis),
              ),
            ],
          ),
        ),
        if (trailing != null) Padding(padding: const EdgeInsets.only(left: 12, bottom: 4), child: trailing),
      ],
    ),
  );
}

/// Section title (22 bold) with an optional accent link («Все», «Расписание») or a secondary label on the right.
class SectionHeader extends StatelessWidget {
  const SectionHeader(this.title, {super.key, this.action, this.onAction, this.trailing});
  final String title;

  /// Accent link when [onAction] is set, otherwise a secondary label.
  final String? action;
  final VoidCallback? onAction;

  /// Any widget instead of [action] (e.g. a counter capsule).
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: Row(
      children: [
        Expanded(
          child: Semantics(header: true, child: Text(title, style: AF.sectionTitle)),
        ),
        if (trailing != null)
          trailing!
        else if (action != null)
          onAction == null
              ? Text(action!, style: AF.caption)
              : TextButton(
                  onPressed: onAction,
                  style: TextButton.styleFrom(
                    minimumSize: const Size(44, 36),
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: Text(action!, style: AF.link),
                ),
      ],
    ),
  );
}

/// Round 38×38 button on [AF.card] (info, ellipsis, settings, calendar, notifications); 44×44 touch target.
class AfCircleButton extends StatelessWidget {
  const AfCircleButton({
    super.key,
    required this.icon,
    this.size = 38,
    this.iconSize = 19,
    this.onTap,
    this.tooltip,
    this.dot = false,
    this.iconColor = AF.text,
    this.color = AF.card,
  });
  final IconData icon;
  final double size, iconSize;
  final Color iconColor, color;
  final VoidCallback? onTap;
  final String? tooltip;

  /// Small accent dot in the corner (e.g. unread notifications).
  final bool dot;

  @override
  Widget build(BuildContext context) {
    final touch = math.max(44.0, size);
    final button = Semantics(
      button: true,
      label: tooltip,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox.square(
          dimension: touch,
          child: Center(
            child: PressScale(
              enabled: onTap != null,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Container(
                    width: size,
                    height: size,
                    decoration: BoxDecoration(color: color, shape: BoxShape.circle),
                    child: Icon(icon, size: iconSize, color: iconColor),
                  ),
                  if (dot)
                    Positioned(
                      right: 1,
                      top: 1,
                      child: Container(
                        width: 9,
                        height: 9,
                        decoration: BoxDecoration(
                          color: AF.exercise,
                          shape: BoxShape.circle,
                          border: Border.all(color: AF.bg, width: 1.5),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    return tooltip == null ? button : Tooltip(message: tooltip!, child: button);
  }
}

/// Square (radius [radius]) or circle with a translucent backing of [color] (15%) and an icon of that color.
class IconBadge extends StatelessWidget {
  const IconBadge({
    super.key,
    required this.icon,
    this.color = AF.exercise,
    this.iconColor,
    this.size = 44,
    this.circle = false,
    this.radius,
    this.alpha = 0.15,
  });
  final IconData icon;
  final Color color;

  /// Icon color when it differs from [color].
  final Color? iconColor;
  final double size;
  final bool circle;
  final double? radius;
  final double alpha;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      color: AF.tint(color, alpha),
      shape: circle ? BoxShape.circle : BoxShape.rectangle,
      borderRadius: circle ? null : BorderRadius.circular(radius ?? size * 0.27),
    ),
    child: Icon(icon, color: iconColor ?? color, size: size * 0.48),
  );
}

/// iOS Settings style list: an [AF.card] block (radius 18) with rows separated by 1 px [AF.sep] lines indented to
/// the text; the last row has no line.
class InsetList extends StatelessWidget {
  const InsetList({super.key, required this.children, this.dividerIndent = 60, this.radius = AF.radiusList});
  final List<Widget> children;

  /// Left inset of the separators (under the row text, past the icon square).
  final double dividerIndent;
  final double radius;

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(radius),
    child: ColoredBox(
      color: AF.card,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0) Divider(height: 1, thickness: 1, indent: dividerIndent, color: AF.sep),
            children[i],
          ],
        ],
      ),
    ),
  );
}

/// Colored 30×30 square (radius 8) with a white or black icon, the leading element of a [ListRow].
class ListIcon extends StatelessWidget {
  const ListIcon(this.icon, {super.key, required this.color, this.iconColor = Colors.white, this.size = 30});
  final IconData icon;
  final Color color, iconColor;
  final double size;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(AF.radiusIcon)),
    child: Icon(icon, size: size * 0.56, color: iconColor),
  );
}

/// Row of an [InsetList]: leading element, title 16 (and an optional subtitle 13), on the right a value 15 in the
/// secondary color and/or a chevron, or any [trailing] widget (e.g. an [AfToggle]).
class ListRow extends StatelessWidget {
  const ListRow({
    super.key,
    this.leading,
    required this.title,
    this.subtitle,
    this.value,
    this.valueColor = AF.textSecondary,
    this.trailing,
    this.chevron,
    this.onTap,
    this.titleColor = AF.text,
    this.padding = const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
  });
  final Widget? leading;
  final String title;
  final String? subtitle;
  final String? value;
  final Color valueColor, titleColor;
  final Widget? trailing;

  /// Shown by default when the row is tappable and has no [trailing].
  final bool? chevron;
  final VoidCallback? onTap;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final showChevron = chevron ?? (onTap != null && trailing == null);
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          child: Padding(
            padding: padding,
            child: Row(
              children: [
                if (leading != null) ...[leading!, const SizedBox(width: 14)],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(title, style: AF.rowTitle.copyWith(color: titleColor)),
                      if (subtitle != null) ...[
                        const SizedBox(height: 2),
                        Text(subtitle!, style: AF.caption),
                      ],
                    ],
                  ),
                ),
                if (value != null) ...[
                  const SizedBox(width: 10),
                  Flexible(
                    child: Text(
                      value!,
                      style: AF.rowValue.copyWith(color: valueColor),
                      textAlign: TextAlign.end,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
                if (trailing != null) ...[const SizedBox(width: 10), trailing!],
                if (showChevron) ...[
                  const SizedBox(width: 6),
                  const Icon(Icons.chevron_right_rounded, color: AF.textTertiary, size: 22),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// iOS switch 51×31: on — Exercise, off — [AF.card2], white knob.
class AfToggle extends StatelessWidget {
  const AfToggle({super.key, required this.value, required this.onChanged});
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) => CupertinoSwitch(
    value: value,
    onChanged: onChanged,
    activeTrackColor: AF.exercise,
    inactiveTrackColor: AF.card2,
    thumbColor: Colors.white,
  );
}

class _PillButton extends StatelessWidget {
  const _PillButton({
    required this.label,
    this.icon,
    this.iconLeading = false,
    required this.onPressed,
    required this.height,
    required this.fontSize,
    required this.loading,
    required this.fill,
    required this.foreground,
    this.badge,
    this.expand = true,
  });
  final String label;
  final IconData? icon;
  final bool iconLeading;
  final VoidCallback? onPressed;
  final double height, fontSize;
  final bool loading, expand;
  final Color fill, foreground;
  final String? badge;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null && !loading;
    final iconWidget = icon == null ? null : Icon(icon, color: foreground, size: fontSize + 3);
    final content = loading
        ? Semantics(
            label: label,
            child: SizedBox.square(
              dimension: 22,
              child: CircularProgressIndicator(strokeWidth: 2.5, color: foreground),
            ),
          )
        // IntrinsicWidth bounds the row in an unbounded parent, so the label can ellipsize in a tight one.
        : IntrinsicWidth(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (iconWidget != null && iconLeading) ...[iconWidget, const SizedBox(width: 8)],
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: foreground, fontSize: fontSize, fontWeight: FontWeight.w600),
                  ),
                ),
                if (iconWidget != null && !iconLeading) ...[const SizedBox(width: 8), iconWidget],
              ],
            ),
          );
    final button = PressScale(
      enabled: enabled,
      child: AnimatedOpacity(
        opacity: onPressed == null ? 0.4 : 1,
        duration: const Duration(milliseconds: 200),
        child: Material(
          color: fill,
          shape: const StadiumBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: enabled
                ? () {
                    HapticFeedback.lightImpact();
                    onPressed!();
                  }
                : null,
            child: Container(
              height: height,
              padding: const EdgeInsets.symmetric(horizontal: 18),
              // Fills a bounded width when [expand]; otherwise (or without a width limit) hugs the label.
              child: Align(widthFactor: expand ? null : 1, child: content),
            ),
          ),
        ),
      ),
    );
    return Semantics(
      button: true,
      enabled: enabled,
      label: badge == null ? null : '$label, $badge',
      excludeSemantics: badge != null,
      child: badge == null
          ? button
          : Stack(
              clipBehavior: Clip.none,
              fit: StackFit.passthrough,
              children: [
                button,
                Positioned(top: -8, right: 10, child: SoonBadge(badge!)),
              ],
            ),
    );
  }
}

/// Main action: capsule filled with Exercise, black 17 semibold text, optional icon (after the text unless
/// [iconLeading]); [onPressed] null dims it, [loading] shows a spinner.
class PrimaryButton extends StatelessWidget {
  const PrimaryButton({
    super.key,
    required this.label,
    this.icon,
    this.iconLeading = false,
    required this.onPressed,
    this.height = 52,
    this.fontSize = 17,
    this.loading = false,
    this.color = AF.exercise,
    this.expand = true,
  });
  final String label;
  final IconData? icon;
  final bool iconLeading;
  final VoidCallback? onPressed;
  final double height, fontSize;
  final bool loading, expand;

  /// Fill instead of Exercise (e.g. the orange «Оформить» on a warning); the text stays black.
  final Color color;

  @override
  Widget build(BuildContext context) => _PillButton(
    label: label,
    icon: icon,
    iconLeading: iconLeading,
    onPressed: onPressed,
    height: height,
    fontSize: fontSize,
    loading: loading,
    fill: color,
    foreground: AF.onAccent,
    expand: expand,
  );
}

/// Secondary action: the same capsule on [AF.card2] (or [AF.card] on black) with white text; [badge] marks a feature
/// that is not available yet («скоро»).
class SecondaryButton extends StatelessWidget {
  const SecondaryButton({
    super.key,
    required this.label,
    this.icon,
    this.iconLeading = true,
    this.onPressed,
    this.badge,
    this.height = 52,
    this.fontSize = 17,
    this.loading = false,
    this.color = AF.card2,
    this.foreground = AF.text,
    this.expand = true,
  });
  final String label;
  final IconData? icon;
  final bool iconLeading;
  final VoidCallback? onPressed;
  final String? badge;
  final double height, fontSize;
  final bool loading, expand;
  final Color color, foreground;

  @override
  Widget build(BuildContext context) => _PillButton(
    label: label,
    icon: icon,
    iconLeading: iconLeading,
    onPressed: onPressed,
    height: height,
    fontSize: fontSize,
    loading: loading,
    fill: color,
    foreground: foreground,
    badge: badge,
    expand: expand,
  );
}

/// Status capsule with a dot on a translucent backing (12%) of [color].
class StatusChip extends StatelessWidget {
  const StatusChip({super.key, required this.label, required this.color, Color? textColor, this.dot = true})
    : textColor = textColor ?? color;
  final String label;
  final Color color, textColor;
  final bool dot;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
    decoration: BoxDecoration(color: AF.tint(color, 0.15), borderRadius: BorderRadius.circular(99)),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (dot) ...[
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 6),
        ],
        Flexible(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: textColor, fontSize: 13, fontWeight: FontWeight.w600),
          ),
        ),
      ],
    ),
  );
}

/// Small capsule label used as a «скоро» marker on controls that are not available yet.
class SoonBadge extends StatelessWidget {
  const SoonBadge(this.label, {super.key});
  final String label;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
    decoration: BoxDecoration(color: AF.card2, borderRadius: BorderRadius.circular(99)),
    child: Text(
      label,
      style: const TextStyle(color: AF.textSecondary, fontSize: 10, fontWeight: FontWeight.w600),
    ),
  );
}

/// Segmented control: an [AF.card] capsule 40 high with padding 3; the selected segment is [AF.card2] with
/// semibold white text, the others secondary. [badges] add a small accent capsule after a label (e.g. «−20%»).
class Segmented extends StatelessWidget {
  const Segmented({
    super.key,
    required this.segments,
    required this.index,
    required this.onChanged,
    this.badges = const {},
    this.height = 40,
  });
  final List<String> segments;
  final int index;
  final ValueChanged<int> onChanged;
  final Map<int, String> badges;
  final double height;

  @override
  Widget build(BuildContext context) => Container(
    height: height,
    padding: const EdgeInsets.all(3),
    decoration: BoxDecoration(color: AF.card, borderRadius: BorderRadius.circular(height / 2)),
    child: LayoutBuilder(
      builder: (context, c) {
        final w = c.maxWidth / segments.length;
        return Stack(
          children: [
            AnimatedPositioned(
              duration: const Duration(milliseconds: 240),
              curve: Curves.easeOutCubic,
              left: w * index,
              top: 0,
              bottom: 0,
              width: w,
              child: Container(
                decoration: BoxDecoration(color: AF.card2, borderRadius: BorderRadius.circular(height / 2)),
              ),
            ),
            Row(
              children: [
                for (var i = 0; i < segments.length; i++)
                  Expanded(
                    child: Semantics(
                      button: true,
                      selected: i == index,
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () {
                          if (i == index) return;
                          HapticFeedback.selectionClick();
                          onChanged(i);
                        },
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          child: Center(
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    segments[i],
                                    style: TextStyle(
                                      color: i == index ? AF.text : AF.textSecondary,
                                      fontSize: 14,
                                      fontWeight: i == index ? FontWeight.w600 : FontWeight.w500,
                                    ),
                                  ),
                                  if (badges[i] != null) ...[
                                    const SizedBox(width: 5),
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                                      decoration: BoxDecoration(
                                        color: AF.exercise,
                                        borderRadius: BorderRadius.circular(99),
                                      ),
                                      child: Text(
                                        badges[i]!,
                                        style: const TextStyle(
                                          color: AF.onAccent,
                                          fontSize: 10,
                                          fontWeight: FontWeight.w700,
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
                    ),
                  ),
              ],
            ),
          ],
        );
      },
    ),
  );
}

/// Filter chip 33 high: selected — white with black text, others — [AF.card] with white text; 14 semibold.
class AfChip extends StatelessWidget {
  const AfChip({super.key, required this.label, required this.selected, required this.onTap});
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    selected: selected,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 44),
        child: Center(
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            height: 33,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: selected ? Colors.white : AF.card,
              borderRadius: BorderRadius.circular(99),
            ),
            child: Text(
              label,
              style: TextStyle(
                color: selected ? Colors.black : AF.text,
                fontSize: 14,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

/// Quick action: a 56 circle on [AF.card] with a colored icon and a 12 caption under it; disabled without [onTap].
class QuickAction extends StatelessWidget {
  const QuickAction({
    super.key,
    required this.icon,
    required this.color,
    required this.label,
    this.onTap,
    this.badge,
  });
  final IconData icon;
  final Color color;
  final String label;
  final VoidCallback? onTap;
  final String? badge;

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    return Semantics(
      button: true,
      enabled: enabled,
      label: badge == null ? label : '$label, $badge',
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Opacity(
          opacity: enabled ? 1 : 0.45,
          child: PressScale(
            enabled: enabled,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Container(
                      width: 56,
                      height: 56,
                      decoration: const BoxDecoration(color: AF.card, shape: BoxShape.circle),
                      child: Icon(icon, color: color, size: 24),
                    ),
                    if (badge != null) Positioned(top: -6, right: -10, child: SoonBadge(badge!)),
                  ],
                ),
                const SizedBox(height: 7),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: AF.text, fontSize: 12, fontWeight: FontWeight.w500),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Pulsing placeholder in the shape of the card that is loading.
class AfSkeleton extends StatefulWidget {
  const AfSkeleton({super.key, required this.height, this.radius = AF.radiusCard, this.width});
  final double height, radius;
  final double? width;

  @override
  State<AfSkeleton> createState() => _AfSkeletonState();
}

class _AfSkeletonState extends State<AfSkeleton> with SingleTickerProviderStateMixin {
  late final _pulse = AnimationController(vsync: this, duration: const Duration(milliseconds: 900))
    ..repeat(reverse: true);

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(
    opacity: Tween(begin: 0.5, end: 1.0).animate(CurvedAnimation(parent: _pulse, curve: Curves.easeInOut)),
    child: Container(
      width: widget.width,
      height: widget.height,
      decoration: BoxDecoration(color: AF.card, borderRadius: BorderRadius.circular(widget.radius)),
    ),
  );
}

/// Bottom sheet on [AF.card] with a grab handle; as tall as its content, up to 90% of the screen.
Future<T?> showAfSheet<T>(BuildContext context, {required WidgetBuilder builder}) => showModalBottomSheet<T>(
  context: context,
  backgroundColor: AF.card,
  showDragHandle: true,
  isScrollControlled: true,
  constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.9),
  shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(AF.radiusHero))),
  builder: (context) => SafeArea(
    child: Padding(
      padding: const EdgeInsets.fromLTRB(AF.side, 0, AF.side, 16),
      child: builder(context),
    ),
  ),
);

/// Activity ring: a track in the ring color (20%) and a progress arc with round caps, starting at the top and going
/// clockwise. Animates 0 → [progress] (~0.8 s, ease-out) when it appears and between values. Progress above 1 keeps
/// the ring full.
class ActivityRing extends StatelessWidget {
  const ActivityRing({
    super.key,
    required this.progress,
    this.color = AF.exercise,
    this.size = 104,
    this.thickness = 12,
    this.trackAlpha = 0.2,
    this.child,
  });
  final double progress;
  final Color color;
  final double size, thickness, trackAlpha;
  final Widget? child;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(begin: 0, end: progress.isFinite ? progress.clamp(0.0, 1.0) : 0.0),
    duration: const Duration(milliseconds: 800),
    curve: Curves.easeOut,
    builder: (context, value, child) => CustomPaint(
      size: Size.square(size),
      painter: _RingPainter(value: value, color: color, thickness: thickness, trackAlpha: trackAlpha),
      child: child,
    ),
    child: SizedBox.square(dimension: size, child: child == null ? null : Center(child: child)),
  );
}

class _RingPainter extends CustomPainter {
  _RingPainter({required this.value, required this.color, required this.thickness, required this.trackAlpha});
  final double value, thickness, trackAlpha;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = (Offset.zero & size).deflate(thickness / 2);
    final track = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = thickness
      ..color = AF.tint(color, trackAlpha);
    canvas.drawArc(rect, 0, math.pi * 2, false, track);
    if (value <= 0) return;
    final arc = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = thickness
      ..strokeCap = StrokeCap.round
      ..color = color;
    canvas.drawArc(rect, -math.pi / 2, math.pi * 2 * value, false, arc);
  }

  @override
  bool shouldRepaint(_RingPainter old) =>
      old.value != value || old.color != color || old.thickness != thickness || old.trackAlpha != trackAlpha;
}

class AfTabItem {
  const AfTabItem({required this.icon, required this.label, this.key});
  final IconData icon;
  final String label;
  final Key? key;
}

/// Floating tab bar: a 62 high capsule 16 from the sides, [AF.card] at 90% with background blur 24, a 1 px white 10%
/// stroke and a shadow; the active tab gets a white 8% capsule and the Exercise color.
class AfTabBar extends StatelessWidget {
  const AfTabBar({super.key, required this.items, required this.index, required this.onSelected});
  final List<AfTabItem> items;
  final int index;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.paddingOf(context).bottom;
    const radius = BorderRadius.all(Radius.circular(AF.tabBarHeight / 2));
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 0, 16, AF.tabBarBottom + bottom),
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: radius,
          boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.5), blurRadius: 24, offset: const Offset(0, 8))],
        ),
        child: ClipRRect(
          borderRadius: radius,
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
            child: Container(
              height: AF.tabBarHeight,
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                borderRadius: radius,
                color: AF.card.withValues(alpha: 0.9),
                border: Border.all(color: Colors.white.withValues(alpha: 0.1)),
              ),
              child: Row(
                children: [
                  for (var i = 0; i < items.length; i++)
                    Expanded(
                      child: _TabButton(item: items[i], selected: i == index, onTap: () => onSelected(i)),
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

class _TabButton extends StatelessWidget {
  const _TabButton({required this.item, required this.selected, required this.onTap});
  final AfTabItem item;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = selected ? AF.exercise : AF.textSecondary;
    return Semantics(
      key: item.key,
      selected: selected,
      button: true,
      label: item.label,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          if (!selected) HapticFeedback.selectionClick();
          onTap();
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOut,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(25),
            color: selected ? Colors.white.withValues(alpha: 0.08) : Colors.transparent,
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(item.icon, size: 22, color: color),
              const SizedBox(height: 3),
              Text(
                item.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 10, color: color, fontWeight: selected ? FontWeight.w600 : FontWeight.w500),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Round avatar: a photo, or initials (or an icon) on the brand gradient #1FACD8 → #0E5E80; with [accent] — on a
/// flat Exercise circle with black initials (trainer avatars in lists).
class AfAvatar extends StatelessWidget {
  const AfAvatar({
    super.key,
    required this.size,
    this.photoUrl,
    required this.initials,
    this.icon,
    this.accent = false,
    this.soft = false,
  });
  final double size;

  /// Photo path from the API; the initials stay visible if it fails to load.
  final String? photoUrl;
  final String initials;
  final IconData? icon;

  /// Flat Exercise circle with black initials.
  final bool accent;

  /// Exercise at 18% with accent initials (lists of trainers).
  final bool soft;

  @override
  Widget build(BuildContext context) {
    final fg = accent ? AF.onAccent : (soft ? AF.exercise : Colors.white);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: accent ? AF.exercise : (soft ? AF.tint(AF.exercise, 0.18) : null),
        gradient: accent || soft ? null : AF.avatarGradient,
        image: photoUrl == null
            ? null
            : DecorationImage(image: NetworkImage(AppConfig.resolve(photoUrl!)), fit: BoxFit.cover, onError: (_, _) {}),
      ),
      alignment: Alignment.center,
      child: photoUrl != null
          ? null
          : icon != null
          ? Icon(icon, color: fg, size: size * 0.42)
          : Text(
              initials,
              style: TextStyle(color: fg, fontSize: size * 0.36, fontWeight: FontWeight.w700, letterSpacing: -0.3),
            ),
    );
  }
}
