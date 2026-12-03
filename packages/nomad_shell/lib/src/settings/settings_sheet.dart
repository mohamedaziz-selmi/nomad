import 'dart:async';

import 'package:flutter/material.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_ui/nomad_ui.dart';

import '../services/device_bridge.dart';
import '../services/shell_services.dart';

/// App settings (shell-owned, opened from Me via `ShellHost.openSettings`):
/// appearance, motion, language, account. Everything is stored on the phone
/// and applies immediately (theme switches are instant, handoff §4).
Future<void> showSettingsSheet(BuildContext context) {
  final scope = ShellScope.of(context);
  return showNomadSheet<void>(
    context: context,
    builder: (context) => _SettingsBody(settings: scope.settings, auth: scope.auth, device: scope.services.device),
  );
}

class _SettingsBody extends StatelessWidget {
  const _SettingsBody({required this.settings, required this.auth, required this.device});

  final AppSettings settings;
  final AuthGateway? auth;
  final DeviceBridge device;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final m = NomadLayout.of(context).screenMargin;
    return ListenableBuilder(
      listenable: settings,
      builder: (context, _) => SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(m, 8, m, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Semantics(header: true, child: const NomadText('Settings', spec: NomadTypeTokens.displayS)),
            const SizedBox(height: 4),
            NomadText('Stored on this phone', spec: NomadTypeTokens.labelMicro, color: c.inkTertiary),
            _Section(
              title: 'Appearance',
              child: _Choices<ThemeMode>(
                value: settings.themeMode,
                options: const [(ThemeMode.system, 'System'), (ThemeMode.light, 'Light'), (ThemeMode.dark, 'Dark')],
                onChanged: (v) => settings.themeMode = v,
              ),
            ),
            _Section(
              title: 'Motion',
              child: MergeSemantics(
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const NomadText('Reduce motion', spec: NomadTypeTokens.titleM),
                          const SizedBox(height: 2),
                          NomadText(
                            'Cuts instead of flights and flows. Also follows your phone setting.',
                            spec: NomadTypeTokens.bodyS,
                            color: c.inkSecondary,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    Switch(
                      value: settings.reduceMotion,
                      activeTrackColor: c.accentMeadow,
                      onChanged: (v) => settings.reduceMotion = v,
                    ),
                  ],
                ),
              ),
            ),
            _Section(
              title: 'SOS',
              child: _SosSettings(settings: settings, device: device),
            ),
            _Section(
              title: 'Language',
              child: _Choices<String?>(
                value: settings.locale?.languageCode,
                options: const [(null, 'System'), ('en', 'English'), ('fr', 'Français')],
                onChanged: (v) => settings.locale = v == null ? null : Locale(v),
              ),
            ),
            if (auth case final a?)
              _Section(
                title: 'Account',
                child: ValueListenableBuilder<NomadSession?>(
                  valueListenable: a.session,
                  builder: (context, session, _) => Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      NomadText(
                        session == null
                            ? 'Signed out'
                            : session.offline
                            ? 'Using NOMAD offline, without an account'
                            : 'Signed in as ${session.displayName}',
                        spec: NomadTypeTokens.titleM,
                      ),
                      if (session?.email case final e?) ...[
                        const SizedBox(height: 2),
                        NomadText(e, spec: NomadTypeTokens.bodyS, color: c.inkSecondary),
                      ],
                      const SizedBox(height: 10),
                      NomadButton.secondary(
                        label: session?.offline == true ? 'Sign in or create an account' : 'Sign out',
                        compact: true,
                        onPressed: () {
                          Navigator.of(context).pop();
                          unawaited(a.signOut());
                        },
                      ),
                    ],
                  ),
                ),
              ),
            const SizedBox(height: 20),
            NomadText(
              'NOMAD 1.0 · design tokens $nomadTokensVersion',
              spec: NomadTypeTokens.labelMicro,
              color: c.inkTertiary,
            ),
          ],
        ),
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    return Container(
      // Full width: the hairline is the section's top border, not its content's.
      width: double.infinity,
      margin: const EdgeInsets.only(top: 18),
      padding: const EdgeInsets.only(top: 12),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: c.lineHairline)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            header: true,
            child: NomadText(title, spec: NomadTypeTokens.labelMicro, color: c.inkTertiary),
          ),
          const SizedBox(height: 8),
          child,
        ],
      ),
    );
  }
}

/// Single-choice row: the selected option is the primary button.
class _Choices<T> extends StatelessWidget {
  const _Choices({required this.value, required this.options, required this.onChanged});

  final T value;
  final List<(T, String)> options;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 8,
      runSpacing: 4,
      children: [
        for (final (v, label) in options)
          Semantics(
            selected: v == value,
            inMutuallyExclusiveGroup: true,
            child: v == value
                ? NomadButton(label: label, compact: true, onPressed: () => onChanged(v))
                : NomadButton.secondary(label: label, compact: true, onPressed: () => onChanged(v)),
          ),
      ],
    );
  }
}

/// SOS: whether Call and Text reach the emergency contact by themselves, and
/// the text they send.
class _SosSettings extends StatefulWidget {
  const _SosSettings({required this.settings, required this.device});

  final AppSettings settings;
  final DeviceBridge device;

  @override
  State<_SosSettings> createState() => _SosSettingsState();
}

class _SosSettingsState extends State<_SosSettings> {
  late final _message = TextEditingController(text: widget.settings.sosMessage);
  String? _problem;

  @override
  void dispose() {
    _message.dispose();
    super.dispose();
  }

  Future<void> _turn(bool on) async {
    if (!on) {
      widget.settings.sosAutomatic = false;
      return;
    }
    // Asked here, calmly, never in the middle of an emergency.
    final ok = await widget.device.askSos();
    if (!mounted) return;
    setState(
      () => _problem = ok ? null : 'NOMAD needs permission to make calls and send texts. Allow both, then try again.',
    );
    widget.settings.sosAutomatic = ok;
  }

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final s = widget.settings;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        MergeSemantics(
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const NomadText('Call and text my contact by themselves', spec: NomadTypeTokens.titleM),
                    const SizedBox(height: 2),
                    NomadText(
                      'On the SOS screen, Call and Text act after a 5-second countdown you can cancel: no second tap. '
                      'Emergency numbers always wait for you to press call.',
                      spec: NomadTypeTokens.bodyS,
                      color: c.inkSecondary,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Switch(value: s.sosAutomatic, activeTrackColor: c.accentMeadow, onChanged: (v) => unawaited(_turn(v))),
            ],
          ),
        ),
        if (_problem case final p?) ...[const SizedBox(height: 8), NomadNotice(p, problem: true)],
        const SizedBox(height: 14),
        NomadTextField(
          label: 'The text',
          controller: _message,
          helper: '{name}, {location} (with a map link) and {time} are filled in when it is sent.',
          minLines: 2,
          maxLines: 5,
          textCapitalization: TextCapitalization.sentences,
          onChanged: (v) => s.sosMessage = v,
        ),
        if (_message.text.trim() != AppSettings.defaultSosMessage)
          NomadButton.ghost(
            label: 'Back to the usual text',
            compact: true,
            onPressed: () => setState(() {
              _message.text = AppSettings.defaultSosMessage;
              s.sosMessage = AppSettings.defaultSosMessage;
            }),
          ),
      ],
    );
  }
}
