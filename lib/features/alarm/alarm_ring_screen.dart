import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/time_utils.dart';
import '../../core/widgets/glass_widgets.dart'
    hide FadeSlideIn, Pressable, PulsingRings;
import '../../data/models/task_item.dart';
import '../../services/notification_service.dart';
import '../../state/app_state.dart';

/// Full-screen alarm. Opens when an alarm notification is tapped (or when the
/// full-screen intent fires over the lock screen), and also by itself when an
/// alarm time arrives while the app is open.
class AlarmRingScreen extends StatefulWidget {
  final ReminderPayload payload;
  const AlarmRingScreen({super.key, required this.payload});

  @override
  State<AlarmRingScreen> createState() => _AlarmRingScreenState();
}

class _AlarmRingScreenState extends State<AlarmRingScreen> {
  Timer? _buzz;
  bool _busy = false;
  bool _allowPop = false;

  @override
  void initState() {
    super.initState();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    if (context.read<AppState>().settings.alarmVibration) {
      HapticFeedback.heavyImpact();
      _buzz = Timer.periodic(const Duration(milliseconds: 1500), (_) {
        HapticFeedback.heavyImpact();
      });
    }
    // Draw the screen first, then start the sound.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_startAlarmSound());
    });
  }

  Future<void> _startAlarmSound() async {
    try {
      await NotificationService.instance.silence(widget.payload);
    } catch (e) {
      debugPrint('Could not silence alarm notification: $e');
    }
    if (!mounted) return;
    try {
      await NotificationService.instance.startAlarmSound(
        soundUri: context.read<AppState>().settings.alarmSoundUri,
      );
    } catch (e) {
      debugPrint('Alarm sound failed: $e');
      if (mounted) {
        toast(
            context, 'Could not play alarm sound. Check your alarm settings.');
      }
    }
  }

  @override
  void dispose() {
    _buzz?.cancel();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    unawaited(NotificationService.instance.stopAlarmSound().catchError((e) {
      debugPrint('Could not stop alarm sound: $e');
    }));
    super.dispose();
  }

  /// Popping the only route leaves a black screen, so close the app instead.
  void _close() {
    final nav = Navigator.of(context);
    if (nav.canPop()) {
      nav.pop();
    } else {
      SystemNavigator.pop();
    }
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
      if (!mounted) return;
      setState(() => _allowPop = true);
      await WidgetsBinding.instance.endOfFrame;
      if (mounted) _close();
    } catch (e) {
      debugPrint('Alarm action failed: $e');
      if (mounted) {
        toast(
            context, 'Could not update this task. The alarm is still active.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _shell({required Widget body, required Widget actions}) {
    final colors = context.glass;
    return Scaffold(
      backgroundColor: colors.background.last,
      body: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [colors.background.first, colors.background.last],
          ),
        ),
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 16, 24, 16),
            child: Column(children: [
              Expanded(
                child: Center(child: SingleChildScrollView(child: body)),
              ),
              const SizedBox(height: 12),
              actions,
            ]),
          ),
        ),
      ),
    );
  }

  Widget _button(
    String label, {
    required VoidCallback? onTap,
    Color? color,
    Color? textColor,
    double height = 56,
  }) {
    final colors = context.glass;
    final background = color ?? colors.tintTop;
    final foreground = textColor ?? colors.text;
    return SizedBox(
      width: double.infinity,
      height: height,
      child: FilledButton(
        onPressed: onTap,
        style: FilledButton.styleFrom(
          backgroundColor: background,
          foregroundColor: foreground,
          disabledBackgroundColor: background.withValues(alpha: 0.4),
          disabledForegroundColor: foreground.withValues(alpha: 0.7),
          padding: const EdgeInsets.symmetric(horizontal: 8),
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        ),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(label,
              style:
                  const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final st = context.watch<AppState>();
    final colors = context.glass;
    final p = widget.payload;
    final t = st.taskById(p.taskId);

    if (t == null || p.slot >= t.times.length) {
      return _shell(
        body: Text('This alarm is no longer available.',
            textAlign: TextAlign.center,
            style: TextStyle(color: colors.text, fontSize: 18)),
        actions: _button('Close', onTap: _close),
      );
    }

    final comp = st.comps[occKey(t.id, p.dateKey, p.slot)];
    final tt = t.times[p.slot];
    final med = t.kind == TaskKind.medicine;
    final snoozeOptions = <int>{5, t.snoozeMinutes, 15}.toList()..sort();

    return PopScope<void>(
      canPop: comp != null || _allowPop,
      child: _shell(
        body: Column(mainAxisSize: MainAxisSize.min, children: [
          const _LiveClock(),
          const SizedBox(height: 24),
          CircleAvatar(
            radius: 56,
            backgroundColor: colors.tintTop,
            child: Icon(t.kind.icon, size: 56, color: t.kind.color),
          ),
          const SizedBox(height: 20),
          Text(t.title,
              textAlign: TextAlign.center,
              style: TextStyle(
                  fontSize: 30,
                  fontWeight: FontWeight.w800,
                  color: colors.text)),
          const SizedBox(height: 8),
          Text(
            [
              'Due ${fmtHm(tt.hour, tt.minute)}',
              if (tt.label.isNotEmpty && t.times.length > 1) tt.label,
              if (t.dose.isNotEmpty) t.dose,
            ].join(', '),
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 16, color: colors.subText),
          ),
          if (t.notes.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(t.notes,
                textAlign: TextAlign.center,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: colors.subText)),
          ],
          if (comp != null) ...[
            const SizedBox(height: 20),
            Text(comp.status == 'done' ? 'Already done' : 'Already skipped',
                style: TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 18,
                    color: colors.text)),
          ],
        ]),
        actions: comp != null
            ? _button('Close', onTap: _close)
            : Column(mainAxisSize: MainAxisSize.min, children: [
                _button(
                  med ? 'I took it' : 'Done',
                  height: 64,
                  color: AppTheme.green,
                  textColor: Colors.black,
                  onTap: _busy
                      ? null
                      : () => _run(() => st.complete(t, p.dateKey, p.slot,
                          source: 'notification')),
                ),
                const SizedBox(height: 10),
                Row(children: [
                  for (var i = 0; i < snoozeOptions.length; i++) ...[
                    if (i > 0) const SizedBox(width: 8),
                    Expanded(
                      child: _button(
                        'Snooze ${snoozeOptions[i]}m',
                        onTap: _busy
                            ? null
                            : () => _run(() => st.snooze(
                                t, p.dateKey, p.slot, snoozeOptions[i])),
                      ),
                    ),
                  ],
                ]),
                const SizedBox(height: 4),
                TextButton(
                  onPressed: _busy
                      ? null
                      : () async {
                          final ok = await confirmGlass(
                            context,
                            'Skip this one?',
                            'Skipping counts as missed for your streak.',
                            confirm: 'Skip',
                            danger: true,
                          );
                          if (ok) {
                            await _run(() => st.skip(t, p.dateKey, p.slot));
                          }
                        },
                  child: Text(med ? 'Skip this dose' : 'Skip',
                      style: TextStyle(
                          color: colors.text,
                          fontSize: 16,
                          fontWeight: FontWeight.w700)),
                ),
              ]),
      ),
    );
  }
}

/// Live clock that rebuilds only itself once per second.
class _LiveClock extends StatefulWidget {
  const _LiveClock();

  @override
  State<_LiveClock> createState() => _LiveClockState();
}

class _LiveClockState extends State<_LiveClock> {
  Timer? _t;
  DateTime _now = DateTime.now();

  @override
  void initState() {
    super.initState();
    _t = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() => _now = DateTime.now());
    });
  }

  @override
  void dispose() {
    _t?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.glass;
    return Text(
      fmtHm(_now.hour, _now.minute),
      style: TextStyle(
        fontSize: 64,
        fontWeight: FontWeight.w800,
        color: colors.text,
      ),
    );
  }
}
