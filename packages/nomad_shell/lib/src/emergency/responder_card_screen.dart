import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_ui/nomad_ui.dart';

import '../services/shell_services.dart';
import 'emergency_style.dart';

/// "Show to a responder" (handoff §3.3): full screen, large type, screen stays
/// awake while it's open. Black on white for daylight legibility.
class ResponderCardScreen extends StatefulWidget {
  const ResponderCardScreen({super.key, required this.card});

  final MedicalCard card;

  @override
  State<ResponderCardScreen> createState() => _ResponderCardScreenState();
}

class _ResponderCardScreenState extends State<ResponderCardScreen> {
  late final ShellServices _services = ShellScope.of(context).services;

  /// Handed over: the phone is pinned to this card.
  bool _pinned = false;

  Future<void> _handOver() async {
    final ok = await _services.device.pinScreen(true);
    if (mounted) setState(() => _pinned = ok);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    unawaited(_services.device.keepScreenOn(true));
  }

  @override
  void dispose() {
    unawaited(_services.device.keepScreenOn(false));
    if (_pinned) unawaited(_services.device.pinScreen(false));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final card = widget.card;
    final heading = NomadTypography.styleFor(NomadTypeTokens.displayM.copyWith(maxScale: 2), color: Em.cardInk);
    final value = NomadTypography.styleFor(
      NomadTypeTokens.titleL.copyWith(size: 26, weight: 700, height: 1.2),
      color: Em.cardInk,
    );
    final label = Em.label(const Color(0xFF555555));

    Widget section(String title, String body) => Padding(
      padding: const EdgeInsets.only(top: 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title.toUpperCase(), style: label),
          const SizedBox(height: 4),
          Text(body, style: value),
        ],
      ),
    );

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.dark.copyWith(
        statusBarColor: const Color(0x00000000),
        systemNavigationBarColor: Em.card,
        systemNavigationBarIconBrightness: Brightness.dark,
      ),
      child: Material(
        color: Em.card,
        child: SafeArea(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(24, 12, 24, 32),
            children: [
              Row(
                children: [
                  Expanded(child: Text('MEDICAL INFORMATION', style: label)),
                  if (!_pinned) ...[
                    EmButton(label: 'Hand over', style: EmButtonStyle.dark, onPressed: () => unawaited(_handOver())),
                    const SizedBox(width: 8),
                  ],
                  EmButton(
                    label: 'Close',
                    style: EmButtonStyle.dark,
                    onPressed: () => Navigator.of(context).maybePop(),
                  ),
                ],
              ),
              if (_pinned) ...[
                const SizedBox(height: 10),
                Text(
                  'If Android asks, tap "Got it": the phone then stays on this card and nothing else can be opened. To leave: swipe up and hold (or hold Back and Overview together).',
                  style: Em.body(const Color(0xFF333333), size: 13.5),
                ),
              ],
              const SizedBox(height: 12),
              // In the local language first: that's who reads this screen abroad.
              if (card.translation case final t?) ...[
                Text('${t.title} · ${t.language}'.toUpperCase(), style: label),
                const SizedBox(height: 4),
                Semantics(header: true, child: Text(card.holderName ?? t.title, style: heading)),
                if (t.allergies.isNotEmpty) section(t.labels['allergies']!, t.allergies.join(', ')),
                if (t.conditions.isNotEmpty) section(t.labels['conditions']!, t.conditions.join(', ')),
                if (t.medications.isNotEmpty) section(t.labels['medicines']!, t.medications.join(', ')),
                if (card.bloodType case final b?) section(t.labels['blood']!, b),
                if (t.notes case final n?) section(t.labels['note']!, n),
                const SizedBox(height: 28),
                Container(height: 1, color: const Color(0x33000000)),
                const SizedBox(height: 16),
                Text("IN THE PERSON'S OWN LANGUAGE", style: label),
              ],
              Semantics(header: true, child: Text(card.holderName ?? 'Medical card', style: heading)),
              if (card.allergies.isNotEmpty) section('Allergies', card.allergies.join(', ')),
              if (card.conditions.isNotEmpty) section('Conditions', card.conditions.join(', ')),
              if (card.medications.isNotEmpty) section('Medication', card.medications.join(', ')),
              if (card.bloodType case final b?) section('Blood type', b),
              if (card.notes case final n?) section('Notes', n),
            ],
          ),
        ),
      ),
    );
  }
}
