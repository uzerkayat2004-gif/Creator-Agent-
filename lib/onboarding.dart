import 'package:material_ui/material_ui.dart';

import 'design.dart';
import 'workspace.dart';

/// Resumable 7-step working interview (ACC-02 & ACC-03).
/// Saves progress after every keystroke; allows skip, resume, and clear
/// confirmation before applying. Keeps publishing and paid spend OFF.
class OnboardingDialog extends StatefulWidget {
  const OnboardingDialog({
    super.key,
    required this.workspace,
    required this.onSaved,
  });

  final Workspace workspace;
  final VoidCallback onSaved;

  @override
  State<OnboardingDialog> createState() => _OnboardingDialogState();
}

class _OnboardingDialogState extends State<OnboardingDialog> {
  static const _steps = [
    ('name', 'Your name', 'What should your creator manager call you?', false),
    ('professional', 'Professional identity', 'Who are you professionally, and what do you make?', true),
    ('channels', 'Channels and accounts', 'Which channels and accounts do you use? Sponsors and streaming are optional.', true),
    ('audience', 'Audience', 'Who do you want to reach on each channel?', true),
    ('week', 'A normal week', 'What does a normal week look like, including cadence and capacity?', true),
    ('hours', 'Schedule & time zone', 'Your local time zone and preferred briefing hours.', true),
    ('founder', 'X & LinkedIn goal', 'What should founder posts achieve on X and LinkedIn?', true),
    ('youtube', 'YouTube goal', 'What kind of history Shorts or videos are you making?', true),
    ('xVoice', 'X voice', 'How should X posts sound? This stays separate from LinkedIn.', true),
    ('linkedinTone', 'LinkedIn tone', 'How should LinkedIn posts sound? Changing this leaves X unchanged.', true),
    ('historyNarration', 'History narration', 'How should history Shorts be narrated?', true),
    ('voice', 'Shared voice notes', 'Any shared tone notes that are not channel-specific.', true),
    ('support', 'Support and examples', 'What help do you want, and any examples of work you like?', true),
    ('private', 'Private topics', 'Comma-separated words never sent to AI models or drafts.', true),
  ];

  late Map<String, dynamic> draft;
  late int step;
  late TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    draft = Map<String, dynamic>.from(
      widget.workspace.data['interview'] ?? widget.workspace.profile,
    );
    final savedStep = widget.workspace.data['interviewStep'];
    step = (savedStep is int) ? savedStep.clamp(0, _steps.length) : 0;
    _controller = TextEditingController(
      text: step < _steps.length ? (draft[_steps[step].$1]?.toString() ?? '') : '',
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _persistDraft() {
    if (step < _steps.length) {
      draft[_steps[step].$1] = _controller.text.trim();
    }
    widget.workspace.data['interview'] = draft;
    widget.workspace.data['interviewStep'] = step;
    widget.workspace.save();
  }

  void _goTo(int next) {
    _persistDraft();
    setState(() {
      step = next.clamp(0, _steps.length);
      _controller.text = step < _steps.length
          ? (draft[_steps[step].$1]?.toString() ?? '')
          : '';
    });
    widget.workspace.data['interviewStep'] = step;
    widget.workspace.save();
  }

  void _confirm() {
    widget.workspace.rows('history').insert(0, {
      'at': now(),
      'profile': Map.of(widget.workspace.profile)..remove('private'),
    });
    widget.workspace.applyInterviewProfile(draft);
    widget.workspace.data.remove('interview');
    widget.workspace.data.remove('interviewStep');
    widget.workspace.data['offerDailyBrief'] = true;
    widget.workspace.data['chatMode'] = 'direct_enter';
    widget.workspace.save();
    widget.onSaved();
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final reviewing = step == _steps.length;
    return Dialog(
      backgroundColor: shade,
      insetPadding: const EdgeInsets.all(14),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(22),
        side: const BorderSide(color: line),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520, maxHeight: 680),
        child: Padding(
          padding: const EdgeInsets.all(22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      reviewing ? 'Confirm working profile' : 'Setup · Step ${step + 1} of ${_steps.length}',
                      style: label.copyWith(fontSize: 19),
                    ),
                  ),
                  action(Icons.close, 'Save & resume later', () {
                    _persistDraft();
                    Navigator.pop(context);
                  }),
                ],
              ),
              const SizedBox(height: 8),
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  value: (step + (reviewing ? 0 : 1)) / _steps.length,
                  minHeight: 4,
                  color: iris,
                  backgroundColor: line,
                ),
              ),
              gapLg,
              if (!reviewing) ...[
                Text(_steps[step].$2, style: label.copyWith(fontSize: 17)),
                const SizedBox(height: 4),
                Text(_steps[step].$3, style: small),
                gap,
                TextField(
                  controller: _controller,
                  maxLines: _steps[step].$4 ? 3 : 1,
                  onChanged: (_) => _persistDraft(),
                  onSubmitted: _steps[step].$4 ? null : (_) => _goTo(step + 1),
                  decoration: const InputDecoration(
                    hintText: 'Skip if you prefer to fill this in later',
                  ),
                ),
                gapLg,
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (step > 0)
                      TextButton(
                        onPressed: () => _goTo(step - 1),
                        child: const Text('Back'),
                      ),
                    Wrap(
                      spacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        TextButton(
                          onPressed: () => _goTo(step + 1),
                          child: const Text('Skip'),
                        ),
                        FilledButton(
                          onPressed: () => _goTo(step + 1),
                          child: Text(step == _steps.length - 1 ? 'Review summary' : 'Next'),
                        ),
                      ],
                    ),
                  ],
                ),
              ] else ...[
                Flexible(
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const Text(
                          'Publishing and paid spend remain OFF. You can edit any field later.',
                          style: small,
                        ),
                        gap,
                        for (final s in _steps)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: pane(
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(s.$2, style: caption),
                                  const SizedBox(height: 2),
                                  Text(
                                    (draft[s.$1]?.toString().trim().isNotEmpty == true)
                                        ? (s.$1 == 'private' ? 'Configured (hidden)' : draft[s.$1].toString())
                                        : '— (skipped)',
                                  ),
                                ],
                              ),
                              color: studioCard,
                              padding: const EdgeInsets.all(10),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                gap,
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    TextButton(
                      onPressed: () => _goTo(_steps.length - 1),
                      child: const Text('Back'),
                    ),
                    FilledButton(onPressed: _confirm, child: const Text('Save profile')),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
