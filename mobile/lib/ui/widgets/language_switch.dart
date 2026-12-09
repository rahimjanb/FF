import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../state/locale_controller.dart';
import '../theme.dart';

const _languageNames = {'ru': 'Русский', 'uz': 'O‘zbekcha'};

/// RU / UZ switch: an [AF.card] capsule 32 high, the selected language on [AF.card2]. Switching changes the app
/// language at once. Each segment keeps a 44 high touch target.
class LanguageSwitch extends StatelessWidget {
  const LanguageSwitch({super.key});

  static const _segment = 40.0;
  static const _height = 32.0;

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<LocaleController>();
    final codes = [for (final l in LocaleController.supported) l.languageCode];
    final index = codes.indexOf(controller.locale.languageCode);
    return SizedBox(
      width: _segment * codes.length + 6,
      height: 44,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Container(
            height: _height,
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(color: AF.card, borderRadius: BorderRadius.circular(_height / 2)),
            child: Stack(
              children: [
                AnimatedPositioned(
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOutCubic,
                  left: _segment * index,
                  top: 0,
                  bottom: 0,
                  width: _segment,
                  child: DecoratedBox(
                    decoration: BoxDecoration(color: AF.card2, borderRadius: BorderRadius.circular(_height / 2)),
                  ),
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (var i = 0; i < codes.length; i++)
                      SizedBox(
                        width: _segment,
                        child: Center(
                          child: AnimatedDefaultTextStyle(
                            duration: const Duration(milliseconds: 200),
                            style: TextStyle(
                              color: i == index ? AF.text : AF.textSecondary,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                            child: Text(codes[i].toUpperCase()),
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
          // Touch targets: the full 44 high strip over each segment.
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 3),
            child: Row(
              children: [
                for (var i = 0; i < codes.length; i++)
                  Semantics(
                    button: true,
                    selected: i == index,
                    label: _languageNames[codes[i]],
                    excludeSemantics: true,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () {
                        if (i == index) return;
                        HapticFeedback.selectionClick();
                        controller.set(Locale(codes[i]));
                      },
                      child: const SizedBox(width: _segment, height: 44),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
