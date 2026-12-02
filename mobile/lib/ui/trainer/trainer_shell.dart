import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';

import '../../l10n/gen/app_localizations.dart';
import '../theme.dart';
import '../widgets/af.dart';
import 'trainer_clients_screen.dart';
import 'trainer_profile_screen.dart';
import 'trainer_requests_screen.dart';
import 'trainer_schedule_screen.dart';

/// Trainer cabinet. All data is scoped to the signed-in trainer by the backend.
class TrainerShell extends StatefulWidget {
  const TrainerShell({super.key});
  @override
  State<TrainerShell> createState() => _TrainerShellState();
}

class _TrainerShellState extends State<TrainerShell> {
  int _index = 0;
  int _generation = 0;

  void _go(int index) => setState(() {
    _index = index;
    _generation++;
  });

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    // Android Back on another tab returns to Requests first; only Back there leaves the app.
    return PopScope(
      canPop: _index == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _go(0);
      },
      child: Scaffold(
        backgroundColor: AF.bg,
        extendBody: true,
        // Every tab scrolls under the floating tab bar and pads itself.
        body: IndexedStack(
          index: _index,
          children: [
            TrainerRequestsScreen(key: ValueKey('r$_generation')),
            TrainerClientsScreen(key: ValueKey('c$_generation')),
            TrainerScheduleScreen(key: ValueKey('s$_generation')),
            TrainerProfileScreen(key: ValueKey('p$_generation')),
          ],
        ),
        bottomNavigationBar: AfTabBar(
          index: _index,
          onSelected: _go,
          items: [
            AfTabItem(icon: CupertinoIcons.tray, label: t.tabRequests),
            AfTabItem(icon: CupertinoIcons.person_2, label: t.tabClients),
            AfTabItem(icon: CupertinoIcons.calendar, label: t.tabSchedule),
            AfTabItem(icon: CupertinoIcons.person_crop_circle, label: t.tabProfile),
          ],
        ),
      ),
    );
  }
}
