import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../engine/production/timeline.dart' show TimelineRefusal;
import '../design.dart';
import 'review.dart';
import 'review_variant.dart';

class ReviewPage extends StatefulWidget {
  const ReviewPage({
    super.key,
    required this.store,
    this.updates,
    this.initialVariant,
  });
  final ReviewStore store;
  final Listenable? updates;
  final String? initialVariant;

  @override
  State<ReviewPage> createState() => _ReviewPageState();
}

class _ReviewPageState extends State<ReviewPage> {
  ReviewStatus? _status;
  List<ReviewVariant> _variants = [];
  String? _selected;
  String _message = '', _question = '';
  bool _busy = false, _failed = false;
  int _loading = 0;

  @override
  void initState() {
    super.initState();
    _selected = widget.initialVariant;
    _refresh();
    widget.updates?.addListener(_refresh);
  }

  @override
  void dispose() {
    widget.updates?.removeListener(_refresh);
    super.dispose();
  }

  void _refresh({bool force = false}) {
    try {
      final status = widget.store.status();
      final old = _status;
      setState(() {
        _status = status;
        if (old?.phase != status.phase || old?.revision != status.revision) {
          _question = '';
          if (!force) _message = '';
        }
      });
      if (force ||
          old?.phase != status.phase ||
          old?.revision != status.revision) {
        _read();
      }
    } catch (_) {
      _loading++;
      setState(() {
        _status = null;
        _variants = [];
      });
    }
  }

  Future<void> _read() async {
    final load = ++_loading;
    try {
      final variants = await widget.store.load();
      if (!mounted || load != _loading) return;
      setState(() {
        _variants = variants;
        _selected = variants.any((v) => v.id == _selected)
            ? _selected
            : variants.firstOrNull?.id;
        _failed = false;
      });
    } catch (_) {
      if (!mounted || load != _loading) return;
      setState(() {
        _variants = [];
        _failed = true;
      });
    }
  }

  Future<bool> _apply(ReviewCommand command) async {
    if (_busy) return false;
    setState(() {
      _busy = true;
      _question = _message = '';
    });
    try {
      final result = await widget.store.apply(command);
      if (!mounted) return false;
      _message = plain(result.message);
      _question = plain(
        result.question,
        result.question.isEmpty ? '' : 'Which part should change?',
      );
      _refresh(force: true);
      return _question.isEmpty;
    } catch (error) {
      if (mounted) {
        _message = plain(
          error is TimelineRefusal ? error.message : null,
          'Couldn’t finish that change. Check the current version and try again.',
        );
        _refresh(force: true);
      }
      return false;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final status = _status;
    final variant = _variants.where((v) => v.id == _selected).firstOrNull;
    void close() => Navigator.maybePop(context);
    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): close},
      child: Focus(
        autofocus: true,
        child: Scaffold(
          body: SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1220),
                child: Column(
                  children: [
                    Row(
                      children: [
                        action(Icons.arrow_back_rounded, 'Back', close),
                        Expanded(
                          child: Text(
                            status?.title ?? 'Private work',
                            style: label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        Icon(
                          Icons.lock_outline_rounded,
                          size: 16,
                          color: muted,
                        ),
                        const SizedBox(width: 5),
                        Text('Private', style: small),
                        const SizedBox(width: 16),
                      ],
                    ),
                    Divider(height: 1, color: line),
                    if (status == null)
                      const Expanded(
                        child: Center(
                          child: Text('This item is no longer available.'),
                        ),
                      )
                    else ...[
                      if (_variants.length > 1)
                        SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 4,
                          ),
                          child: Row(
                            children: [
                              for (final v in _variants)
                                Padding(
                                  padding: const EdgeInsets.only(right: 8),
                                  child: ChoiceChip(
                                    showCheckmark: false,
                                    selected: v == variant,
                                    label: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(v.destination),
                                        Text(
                                          ' · ${v.current.label} · '
                                          '${v.approved ? 'Approved' : 'Not approved'}',
                                          style: small,
                                        ),
                                      ],
                                    ),
                                    avatar: v.approved
                                        ? Icon(
                                            Icons.check_circle_outline,
                                            color: mint,
                                            size: 16,
                                          )
                                        : null,
                                    onSelected: _busy
                                        ? null
                                        : (_) => setState(() {
                                            _selected = v.id;
                                            _message = _question = '';
                                          }),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      Expanded(
                        child: LayoutBuilder(
                          builder: (context, box) {
                            final summary = _Progress(
                              status: status,
                              message: _message,
                              question: _question,
                              busy: _busy,
                              compact: variant != null,
                              perform: (a) =>
                                  _apply(ReviewCommand(status.scope, a)),
                            );
                            if (variant == null) {
                              return Center(
                                child: SingleChildScrollView(
                                  padding: const EdgeInsets.all(18),
                                  child: ConstrainedBox(
                                    constraints: const BoxConstraints(
                                      maxWidth: 560,
                                    ),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.stretch,
                                      children: [
                                        summary,
                                        if (_failed)
                                          TextButton(
                                            onPressed: _read,
                                            child: const Text(
                                              'Couldn’t load the preview. Try again',
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                ),
                              );
                            }
                            return ReviewVariantView(
                              key: ValueKey((variant.id, variant.accountRef)),
                              scope: status.scope,
                              variant: variant,
                              summary: summary,
                              busy: _busy,
                              perform: _apply,
                            );
                          },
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
    );
  }
}

class _Progress extends StatelessWidget {
  const _Progress({
    required this.status,
    required this.message,
    required this.question,
    required this.busy,
    required this.compact,
    required this.perform,
  });
  final ReviewStatus status;
  final String message, question;
  final bool busy, compact;
  final ValueChanged<ReviewAction> perform;

  @override
  Widget build(BuildContext context) {
    final phase = status.phase;
    final color = switch (phase) {
      ReviewPhase.failed => coral,
      ReviewPhase.footage || ReviewPhase.blocked => amber,
      ReviewPhase.ready || ReviewPhase.preview => mint,
      _ => muted,
    };
    final decision = question.isNotEmpty ? question : status.decision;
    final controls = status.controls;
    final fraction = status.progress;
    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                status.label,
                style: label.copyWith(
                  color: color,
                  fontSize: compact ? 15 : 20,
                ),
              ),
            ),
            if (busy)
              const SizedBox.square(
                dimension: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            else if (fraction != null)
              Text('${(fraction * 100).round()}%', style: small),
          ],
        ),
        if (fraction != null) ...[
          gap,
          LinearProgressIndicator(
            value: fraction,
            minHeight: 5,
            color: color,
            borderRadius: BorderRadius.circular(8),
          ),
        ],
        if (status.detail.isNotEmpty && status.detail != decision) ...[
          gap,
          Text(status.detail, style: small),
        ],
        if (!compact && status.steps.isNotEmpty) ...[
          gapLg,
          for (final step in status.steps)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                children: [
                  Icon(
                    step.done
                        ? Icons.check_circle_rounded
                        : Icons.radio_button_unchecked_rounded,
                    color: step.done ? mint : dim,
                    size: 18,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      step.title,
                      style: step.done ? small : label.copyWith(fontSize: 14),
                    ),
                  ),
                ],
              ),
            ),
        ],
        if (decision.isNotEmpty) ...[
          gap,
          Semantics(liveRegion: true, child: Text(decision, style: label)),
        ],
        if (message.isNotEmpty && message != decision) ...[
          gap,
          Semantics(
            liveRegion: true,
            child: Text(message, style: small.copyWith(color: ink)),
          ),
        ],
        if (controls.isNotEmpty) ...[
          gap,
          Wrap(
            spacing: 8,
            children: [
              for (final a in controls)
                if (a == ReviewAction.cancel)
                  TextButton(
                    onPressed: busy ? null : () => perform(a),
                    child: const Text('Cancel'),
                  )
                else
                  FilledButton(
                    onPressed: busy ? null : () => perform(a),
                    child: Text(switch (a) {
                      ReviewAction.pause => 'Pause',
                      ReviewAction.retry => 'Retry',
                      _ => 'Resume',
                    }),
                  ),
            ],
          ),
        ],
      ],
    );
    if (compact) return body;
    return Container(
      decoration: BoxDecoration(
        color: studioRail,
        border: Border.all(color: line),
        borderRadius: BorderRadius.circular(22),
      ),
      padding: const EdgeInsets.all(22),
      child: body,
    );
  }
}
