import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:nomad_ui/nomad_ui.dart';

import 'iroh_brain.dart';
import 'iroh_settings.dart';
import 'iroh_wake_word.dart';

/// Iroh's settings: this person's consent to the online brain (and which one,
/// when the app has two), his thoughts, voice, music and "Hey Iroh". API keys
/// are built into the app, never typed here.
class IrohSettingsSheet extends StatefulWidget {
  const IrohSettingsSheet({
    super.key,
    required this.settings,
    required this.userId,
    this.wakeWord = false,
    this.music = false,
    this.askMicrophone,
    this.wake,
  });

  final IrohSettings settings;
  final String userId;

  /// This build can hear "Hey Iroh" (the switch only shows then).
  final bool wakeWord;

  /// This build has tea-room music (the switch only shows then).
  final bool music;

  /// Asks Android for the microphone when "Hey Iroh" is turned on; true if allowed.
  final Future<bool> Function()? askMicrophone;

  /// "Hey Iroh" itself, for the "Try it" check.
  final IrohWakeWord? wake;

  @override
  State<IrohSettingsSheet> createState() => _IrohSettingsSheetState();
}

class _IrohSettingsSheetState extends State<IrohSettingsSheet> {
  /// The microphone was refused when "Hey Iroh" was turned on.
  bool _micRefused = false;

  Future<void> _wake(bool on) async {
    final s = widget.settings;
    if (!on) {
      s.wake.value = false;
      return;
    }
    final allowed = await (widget.askMicrophone?.call() ?? Future.value(true));
    if (!mounted) return;
    setState(() => _micRefused = !allowed);
    s.wake.value = allowed;
  }

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final m = NomadLayout.of(context).screenMargin;
    final s = widget.settings;
    final p = s.provider;
    return ListenableBuilder(
      listenable: Listenable.merge([s, s.wake]),
      builder: (context, _) => ListView(
        padding: EdgeInsets.fromLTRB(m, 8, m, 32),
        children: [
          Semantics(header: true, child: const NomadText("Iroh's settings", spec: NomadTypeTokens.displayS)),
          const SizedBox(height: 4),
          NomadText(
            s.hasKey
                ? 'Stored on this phone. Without the internet, Iroh uses his offline mind.'
                : 'Stored on this phone. This app was built without an online brain: Iroh uses his offline mind.',
            spec: NomadTypeTokens.bodyS,
            color: c.inkSecondary,
          ),
          // A choice only when the app was built with keys for both.
          if (s.providers.length > 1)
            NomadSection(
              title: 'Online brain',
              children: [
                const SizedBox(height: 4),
                NomadChoiceRow<IrohProvider>(
                  value: p,
                  options: [for (final x in s.providers) (x, x.label)],
                  onChanged: (x) => s.provider = x,
                ),
              ],
            ),
          NomadSection(
            title: 'Privacy',
            children: [
              if (s.hasKey)
                _Switch(
                  title: 'Send my questions online',
                  detail: 'Your messages, and what Iroh looks up to answer them, go to ${p.label}. ${p.privacy}',
                  value: s.consent(widget.userId) ?? false,
                  onChanged: (v) => s.setConsent(widget.userId, v),
                ),
              _Switch(
                title: 'Remember our conversations',
                detail: 'Kept on this phone, encrypted. He recalls short summaries of the last few, and looks further back only when you mention something. Past conversations: the clock at the top.',
                value: s.remember,
                onChanged: (v) => s.remember = v,
              ),
            ],
          ),
          NomadSection(
            title: 'His way',
            children: [
              _Switch(
                title: 'A thought when he opens',
                detail: 'One of his sayings, fitted to where you are, your journey and the hour.',
                value: s.thoughts,
                onChanged: (v) => s.thoughts = v,
              ),
            ],
          ),
          NomadSection(
            title: 'Voice',
            children: [
              _Switch(
                title: 'Iroh speaks his replies',
                detail: "In his own voice when he's online; the phone's voice otherwise.",
                value: s.voice,
                onChanged: (v) => s.voice = v,
              ),
              if (widget.music)
                _Switch(
                  title: 'Music in his tea room',
                  detail: 'Very quiet, only while his full screen is open. Never over your own music.',
                  value: s.music,
                  onChanged: (v) => s.music = v,
                ),
              if (widget.wakeWord)
                _Switch(
                  title: '"Hello Nomad"',
                  detail: _micRefused
                      ? 'NOMAD needs the microphone to hear "Hello Nomad". Allow it in Android settings → Apps → NOMAD → Permissions, then turn this on.'
                      : 'Say "Hello Nomad" (or "Hey Iroh") to open him, while NOMAD is open and in front. Recognised on this phone; nothing is recorded or sent. Uses the microphone.',
                  value: s.wake.value,
                  onChanged: (v) => _wake(v),
                ),
              if (widget.wakeWord && s.wake.value && widget.wake != null) _WakeTest(wake: widget.wake!),
            ],
          ),
        ],
      ),
    );
  }
}

class _Switch extends StatelessWidget {
  const _Switch({required this.title, required this.detail, required this.value, required this.onChanged});

  final String title;
  final String detail;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    return MergeSemantics(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  NomadText(title, spec: NomadTypeTokens.titleM),
                  const SizedBox(height: 2),
                  NomadText(detail, spec: NomadTypeTokens.bodyS, color: c.inkSecondary),
                ],
              ),
            ),
            const SizedBox(width: 12),
            Switch(value: value, activeTrackColor: c.accentMeadow, onChanged: onChanged),
          ],
        ),
      ),
    );
  }
}

/// "Try it": listens while open, shows how loud the microphone hears you, and
/// says so when it catches "Hey Iroh". Tells apart a deaf microphone from a
/// phrase the model didn't recognise.
class _WakeTest extends StatefulWidget {
  const _WakeTest({required this.wake});

  final IrohWakeWord wake;

  @override
  State<_WakeTest> createState() => _WakeTestState();
}

class _WakeTestState extends State<_WakeTest> {
  bool _on = false;
  int _heard = 0;
  StreamSubscription<void>? _sub;
  String? _saved;

  static const _files = MethodChannel('nomad/files');

  /// Into Downloads, to send to whoever tunes "Hey Iroh".
  Future<void> _save() async {
    final wav = widget.wake.testRecording();
    if (wav == null) return;
    final t = DateTime.now();
    String two(int n) => n.toString().padLeft(2, '0');
    final name =
        'hey-iroh-test-${t.year}${two(t.month)}${two(t.day)}-${two(t.hour)}${two(t.minute)}${two(t.second)}.wav';
    String where;
    try {
      where =
          await _files.invokeMethod<String>('saveToDownloads', {'name': name, 'mime': 'audio/wav', 'bytes': wav}) ??
          name;
    } catch (e) {
      where = 'not saved ($e)';
    }
    if (mounted) setState(() => _saved = where);
  }

  Future<void> _toggle() async {
    if (_on) return _stop();
    setState(() {
      _on = true;
      _heard = 0;
      _saved = null;
    });
    _sub = widget.wake.heardInTest.listen((_) {
      if (mounted) setState(() => _heard++);
    });
    await widget.wake.beginTest();
  }

  Future<void> _stop() async {
    await _sub?.cancel();
    _sub = null;
    if (mounted) setState(() => _on = false);
    await widget.wake.endTest();
  }

  @override
  void dispose() {
    unawaited(_sub?.cancel());
    if (_on) unawaited(widget.wake.endTest());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    return Padding(
      padding: const EdgeInsets.only(top: 4, bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          NomadButton.secondary(label: _on ? 'Stop the test' : 'Try "Hello Nomad"', compact: true, onPressed: _toggle),
          if (_on) ...[
            const SizedBox(height: 10),
            Semantics(
              liveRegion: true,
              child: NomadText(
                _heard > 0
                    ? 'Heard you${_heard > 1 ? ' ($_heard times)' : ''}. It works on this phone.'
                    : 'Listening… say "Hello Nomad" at a normal voice. The bar should move when you speak.',
                spec: NomadTypeTokens.bodyS,
                color: _heard > 0 ? c.accentMeadow : c.inkSecondary,
              ),
            ),
            const SizedBox(height: 6),
            // Which half it caught on its own: tells a missed "Hey" from a missed "Iroh".
            ValueListenableBuilder<Set<String>>(
              valueListenable: widget.wake.partsHeard,
              builder: (context, parts, _) => NomadText(
                'Heard on their own: "Hello" ${parts.contains('HELLO') ? '✓' : '–'}   "Nomad" ${parts.contains('NOMAD') ? '✓' : '–'}',
                spec: NomadTypeTokens.bodyS,
                color: c.inkTertiary,
              ),
            ),
            const SizedBox(height: 8),
            ExcludeSemantics(
              child: ValueListenableBuilder<double>(
                valueListenable: widget.wake.level,
                builder: (context, v, _) => ClipRRect(
                  borderRadius: BorderRadius.circular(3),
                  child: LinearProgressIndicator(
                    value: v,
                    minHeight: 6,
                    color: c.accentMeadow,
                    backgroundColor: c.surfaceSunken,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 10),
            NomadButton.ghost(label: 'Save the recording', compact: true, onPressed: () => unawaited(_save())),
            NomadText(
              _saved == null
                  ? 'Keeps the last 8 seconds the test heard, as a file in Downloads. Nothing is saved unless you tap it.'
                  : 'Saved: $_saved',
              spec: NomadTypeTokens.bodyS,
              color: c.inkTertiary,
            ),
          ],
        ],
      ),
    );
  }
}
