import 'package:flutter/material.dart';
import 'package:nomad_ui/nomad_ui.dart';

import 'feedback_models.dart';
import 'service_catalog.dart';
import 'speech/feedback_dictation.dart';

class FeedbackServicePicker extends StatelessWidget {
  const FeedbackServicePicker({
    super.key,
    required this.type,
    required this.selectedRef,
    required this.catalog,
    required this.onChanged,
  });

  final FeedbackServiceType type;
  final String? selectedRef;
  final FeedbackServiceCatalog catalog;
  final void Function(FeedbackServiceType type, FeedbackServiceOption? option) onChanged;

  @override
  Widget build(BuildContext context) {
    final options = catalog.optionsFor(type);
    final selected = options.where((option) => option.ref == selectedRef).firstOrNull;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        DropdownButtonFormField<FeedbackServiceType>(
          key: const Key('feedback-service-type'),
          isExpanded: true,
          initialValue: type,
          decoration: const InputDecoration(labelText: 'Service type'),
          items: [
            for (final value in FeedbackServiceType.values)
              DropdownMenuItem(
                value: value,
                child: Text(value.label, maxLines: 1, overflow: TextOverflow.ellipsis),
              ),
          ],
          onChanged: (value) {
            if (value != null) onChanged(value, null);
          },
        ),
        const SizedBox(height: 12),
        if (options.isEmpty)
          NomadCard(
            child: NomadText(
              'There are no ${type.label.toLowerCase()} items to select yet. Add one in Bookings first.',
              spec: NomadTypeTokens.bodyS,
              color: context.nomadColors.inkSecondary,
            ),
          )
        else
          DropdownButtonFormField<String>(
            key: const Key('feedback-service-item'),
            initialValue: selected?.ref,
            isExpanded: true,
            decoration: InputDecoration(labelText: 'Select ${type.label.toLowerCase()}'),
            items: [
              for (final option in options)
                DropdownMenuItem(
                  value: option.ref,
                  child: Text(option.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                ),
            ],
            onChanged: (ref) {
              if (ref == null) return;
              onChanged(type, options.firstWhere((option) => option.ref == ref));
            },
          ),
        if (selected != null) ...[
          const SizedBox(height: 10),
          NomadCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                NomadText(selected.name, spec: NomadTypeTokens.titleM),
                const SizedBox(height: 4),
                NomadText(selected.details, spec: NomadTypeTokens.bodyS, color: context.nomadColors.inkSecondary),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class StarRatingInput extends StatelessWidget {
  const StarRatingInput({super.key, required this.rating, required this.onChanged});

  final int rating;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) => Semantics(
    label: 'Rating: $rating out of 5 stars',
    child: Row(
      children: [
        for (var star = 1; star <= 5; star++)
          IconButton(
            key: Key('rating-star-$star'),
            tooltip: '$star star${star == 1 ? '' : 's'}',
            onPressed: () => onChanged(star),
            icon: Icon(star <= rating ? Icons.star_rounded : Icons.star_outline_rounded),
            color: context.nomadColors.accentMeadow,
          ),
        const SizedBox(width: 4),
        NomadText('$rating / 5', spec: NomadTypeTokens.labelMicro),
      ],
    ),
  );
}

class FeedbackStatusBadge extends StatelessWidget {
  const FeedbackStatusBadge({super.key, required this.label, this.emphasis = false});

  final String label;
  final bool emphasis;

  @override
  Widget build(BuildContext context) {
    final colors = context.nomadColors;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: emphasis ? colors.stateSelectedBg : colors.surfaceSunken,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        child: NomadText(
          label,
          spec: NomadTypeTokens.labelMicro,
          color: emphasis ? colors.stateSelectedFg : colors.inkSecondary,
        ),
      ),
    );
  }
}

class FeedbackField extends StatelessWidget {
  const FeedbackField({
    super.key,
    required this.label,
    required this.controller,
    this.maxLines = 1,
    this.required = true,
    this.focusNode,
    this.textInputAction,
    this.onFieldSubmitted,
    this.dictationId,
  });

  final String label;
  final TextEditingController controller;
  final int maxLines;
  final bool required;
  final FocusNode? focusNode;
  final TextInputAction? textInputAction;
  final ValueChanged<String>? onFieldSubmitted;

  /// Adds a microphone to dictate into this field (unique on screen); null: typing only.
  final String? dictationId;

  @override
  Widget build(BuildContext context) => TextFormField(
    controller: controller,
    focusNode: focusNode,
    maxLines: maxLines,
    textInputAction: textInputAction,
    textCapitalization: TextCapitalization.sentences,
    onFieldSubmitted: onFieldSubmitted,
    decoration: InputDecoration(
      labelText: label,
      alignLabelWithHint: maxLines > 1,
      suffixIcon: dictationId == null
          ? null
          : DictationButton(id: dictationId!, controller: controller, label: 'Dictate ${label.toLowerCase()}'),
    ),
    validator: required
        ? (value) => value == null || value.trim().isEmpty ? 'Enter ${label.toLowerCase()}.' : null
        : null,
  );
}

String feedbackDate(DateTime value) => '${value.day}/${value.month}/${value.year}';

String feedbackDateTime(DateTime value) =>
    '${feedbackDate(value)} ${value.hour.toString().padLeft(2, '0')}:${value.minute.toString().padLeft(2, '0')}';
