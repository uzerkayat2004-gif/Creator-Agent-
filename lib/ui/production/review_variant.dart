import 'package:material_ui/material_ui.dart';

import '../artwork_preview.dart';
import '../design.dart';
import 'review.dart';
import 'review_player.dart';

class ReviewVariantView extends StatefulWidget {
  const ReviewVariantView({
    super.key,
    required this.scope,
    required this.variant,
    required this.summary,
    required this.busy,
    required this.perform,
  });
  final ReviewScope scope;
  final ReviewVariant variant;
  final Widget summary;
  final bool busy;
  final Future<bool> Function(ReviewCommand) perform;

  @override
  State<ReviewVariantView> createState() => _ReviewVariantViewState();
}

class _ReviewVariantViewState extends State<ReviewVariantView> {
  final _player = GlobalKey<ReviewPlayerState>();
  final _input = TextEditingController();
  final _details = ScrollController();
  final _panelKey = GlobalKey();
  int? _lastPosition;
  bool _before = false;
  int _slide = 0;
  final _slideInputs = <int, String>{};

  void _move(int delta) {
    _slideInputs[_slide] = _input.text;
    setState(() {
      _slide += delta;
      _input.text = _slideInputs[_slide] ?? '';
    });
  }

  ReviewVariant get variant => widget.variant;
  ReviewVersion get version => _before ? variant.before! : variant.current;
  bool has(ReviewAction action) => !_before && variant.actions.contains(action);

  @override
  void dispose() {
    _input.dispose();
    _details.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(ReviewVariantView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (variant.current.id != oldWidget.variant.current.id) {
      _lastPosition = null;
      _slideInputs.clear();
      _input.clear();
    }
    if (variant.current.id != oldWidget.variant.current.id ||
        variant.before == null) {
      _before = false;
    }
    if (_slide >= version.slides.length) _slide = 0;
  }

  VoidCallback? _submit(ReviewAction action, {int? cover}) {
    if (widget.busy) return null;
    return () async {
      final writing =
          action == ReviewAction.revise || action == ReviewAction.feedback;
      final text = writing ? _input.text.trim() : '';
      if (writing && text.isEmpty) return;
      final accepted = await widget.perform(
        ReviewCommand(
          widget.scope,
          action,
          variant: variant,
          text: text,
          slide: version.slides.isEmpty ? null : _slide,
          cover: cover,
          positionMs: _player.currentState?.positionMs ?? _lastPosition,
        ),
      );
      if (!mounted) return;
      if (accepted && writing) _input.clear();
      if (_details.hasClients) _details.jumpTo(0);
    };
  }

  Widget _image(ReviewImage image) => Image(
    image: artworkPreview(image.path),
    fit: BoxFit.contain,
    semanticLabel: image.alt,
    errorBuilder: (_, _, _) => const Center(child: Text('Picture unavailable')),
  );

  Widget _preview() {
    final v = version;
    if (v.video != null)
      return ReviewPlayer(
        v,
        key: _player,
        piece: (widget.scope.projectId, widget.scope.itemId),
      );
    if (v.covers.isNotEmpty && v.slides.isEmpty) {
      final index = v.cover ?? 0;
      return _image(
        v.covers[index >= 0 && index < v.covers.length ? index : 0],
      );
    }
    if (v.slides.isNotEmpty) {
      final picture = v.slides[_slide];
      return Column(
        children: [
          Expanded(child: SizedBox.expand(child: _image(picture))),
          if (v.slides.length > 1)
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                action(
                  Icons.chevron_left_rounded,
                  'Previous slide',
                  _slide == 0 ? null : () => _move(-1),
                ),
                Flexible(
                  child: Text(
                    'Slide ${_slide + 1} of ${v.slides.length}',
                    style: small,
                  ),
                ),
                action(
                  Icons.chevron_right_rounded,
                  'Next slide',
                  _slide == v.slides.length - 1 ? null : () => _move(1),
                ),
              ],
            ),
        ],
      );
    }
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: _copy(),
    );
  }

  Widget _copy() {
    final v = version;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (v.title.isNotEmpty) ...[
          SelectableText(v.title, style: label.copyWith(fontSize: 20)),
          gap,
        ],
        if (v.copy.isNotEmpty)
          SelectableText(
            v.copy,
            style: small.copyWith(fontSize: 16, height: 1.55, color: ink),
          ),
        if (v.description.isNotEmpty) ...[
          gap,
          SelectableText(v.description, style: small),
        ],
        if (v.video == null &&
            v.covers.isEmpty &&
            v.slides.isEmpty &&
            v.copy.isEmpty &&
            v.title.isEmpty &&
            v.description.isEmpty)
          Text('No preview available for this version.', style: small),
      ],
    );
  }

  Widget _versionBar() => LayoutBuilder(
    builder: (context, box) => Row(
      children: [
        if (variant.before != null)
          ConstrainedBox(
            constraints: BoxConstraints(maxWidth: box.maxWidth * .5),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Container(
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(
                  color: studioCard,
                  borderRadius: BorderRadius.circular(22),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final previous in [true, false])
                      TextButton(
                        style: TextButton.styleFrom(
                          backgroundColor: _before == previous
                              ? studioRaised
                              : Colors.transparent,
                          foregroundColor: _before == previous ? ink : muted,
                          minimumSize: const Size(0, 35),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        onPressed: widget.busy
                            ? null
                            : () => setState(() {
                                _before = previous;
                                if (_slide >= version.slides.length) _slide = 0;
                              }),
                        child: Text(previous ? 'Before' : 'After'),
                      ),
                  ],
                ),
              ),
            ),
          ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            version.label,
            style: small,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        if (has(ReviewAction.undo))
          action(Icons.undo_rounded, 'Undo', _submit(ReviewAction.undo)),
        if (has(ReviewAction.redo))
          action(Icons.redo_rounded, 'Redo', _submit(ReviewAction.redo)),
      ],
    ),
  );

  Widget _navigation(String title, List<ReviewCue> cues) => ExpansionTile(
    key: ValueKey((version.id, title)),
    tilePadding: EdgeInsets.zero,
    title: Text('$title · ${cues.length}', style: label),
    children: [
      for (final c in cues)
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: Text(reviewTime(c.startMs), style: small),
          title: Text(c.text, style: small.copyWith(color: ink)),
          onTap: () => _player.currentState?.seek(c.startMs),
        ),
    ],
  );

  Widget _editor() {
    final revise = has(ReviewAction.revise);
    final feedback = has(ReviewAction.feedback);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextField(
          controller: _input,
          enabled: !widget.busy,
          minLines: 2,
          maxLines: 5,
          decoration: InputDecoration(
            hintText: revise
                ? variant.id.startsWith('visual:')
                      ? 'Title: New heading, Body: New wording, or Caption: New caption'
                      : version.slides.length > 1
                      ? 'What should change on slide ${_slide + 1}?'
                      : 'What should change for ${variant.destination}?'
                : 'Add a private note',
          ),
        ),
        const SizedBox(height: 6),
        ValueListenableBuilder(
          valueListenable: _input,
          builder: (context, value, _) => Wrap(
            spacing: 8,
            children: [
              if (revise)
                FilledButton(
                  onPressed: value.text.trim().isEmpty
                      ? null
                      : _submit(ReviewAction.revise),
                  child: const Text('Revise'),
                ),
              if (feedback)
                TextButton(
                  onPressed: value.text.trim().isEmpty
                      ? null
                      : _submit(ReviewAction.feedback),
                  child: const Text('Save private note'),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _panel({required bool inline, required bool media}) {
    final v = version;
    final timeline = v.timeline;
    final selected = v.slides.isEmpty ? null : v.slides[_slide];
    final feedback = _before ? variant.beforeFeedback : variant.feedback;
    return SingleChildScrollView(
      controller: _details,
      padding: const EdgeInsets.fromLTRB(18, 14, 18, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          widget.summary,
          const SizedBox(height: 4),
          Text(
            [
              variant.destination,
              if (variant.accountLabel.isNotEmpty) variant.accountLabel,
              v.label,
              if (_before)
                'Earlier version'
              else
                variant.approved ? 'Approved privately' : 'Not approved',
            ].join(' · '),
            style: small,
          ),
          gap,
          if (inline) ...[_versionBar(), gap],
          for (final warning in v.warnings)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text(warning, style: small.copyWith(color: amber)),
            ),
          if (v.missingMedia)
            Text(
              'Some media is unavailable. Check the original files.',
              style: small.copyWith(color: amber),
            ),
          if (media || inline) _copy(),
          if (selected != null && selected.alt.isNotEmpty)
            Text(selected.alt, style: small),
          if (!_before && v.changed.isNotEmpty) ...[
            gap,
            Text('What changed', style: label),
            const SizedBox(height: 4),
            Text(v.changed, style: small),
          ],
          if (_before) ...[
            gap,
            Text('Switch to After to make changes.', style: small),
          ],
          if (has(ReviewAction.revise) || has(ReviewAction.feedback)) ...[
            gapLg,
            _editor(),
          ],
          if (feedback.isNotEmpty) ...[
            gap,
            Text('Private notes', style: label),
            for (final note in feedback) Text(note, style: small),
          ],
          gap,
          if (timeline != null && v.video != null) ...[
            if (timeline.chapters.isNotEmpty)
              _navigation('Chapters', timeline.chapters),
            if (timeline.shots.isNotEmpty) _navigation('Shots', timeline.shots),
            if (timeline.captions.isNotEmpty)
              _navigation('Captions', timeline.captions),
          ],
          if (v.covers.isNotEmpty) ...[
            gap,
            Text('Cover', style: label),
            gap,
            Wrap(
              spacing: 12,
              runSpacing: 10,
              children: [
                for (final (i, image) in v.covers.indexed)
                  Semantics(
                    selected: v.cover == i,
                    child: InkWell(
                      onTap: has(ReviewAction.cover) && v.cover != i
                          ? _submit(ReviewAction.cover, cover: i)
                          : null,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            padding: const EdgeInsets.all(3),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                color: v.cover == i ? mint : line,
                                width: 2,
                              ),
                            ),
                            width: 128,
                            height: 115,
                            child: _image(image),
                          ),
                          Text(
                            v.cover == i
                                ? 'Selected · ${i + 1}'
                                : 'Cover ${i + 1}',
                            style: caption,
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ],
          if (v.notes.isNotEmpty)
            ExpansionTile(
              title: Text('Review notes', style: label),
              tilePadding: EdgeInsets.zero,
              children: [
                for (final note in v.notes)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text(note, style: small),
                  ),
              ],
            ),
          if (!_before) ...[
            gapLg,
            if (has(ReviewAction.approve) || has(ReviewAction.export)) ...[
              Text(
                'Approval and export cover ${variant.destination} · ${v.label} only.',
                style: small,
              ),
              gap,
            ],
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                if (has(ReviewAction.preview))
                  FilledButton(
                    onPressed: _submit(ReviewAction.preview),
                    child: const Text('Make preview'),
                  ),
                if (has(ReviewAction.finish))
                  OutlinedButton(
                    onPressed: _submit(ReviewAction.finish),
                    child: const Text('Render private cut'),
                  ),
                if (has(ReviewAction.pin) || variant.pinned)
                  TextButton.icon(
                    icon: Icon(
                      variant.pinned ? Icons.push_pin : Icons.push_pin_outlined,
                      size: 17,
                    ),
                    label: Text(variant.pinned ? 'Pinned' : 'Pin version'),
                    onPressed: variant.pinned
                        ? null
                        : _submit(ReviewAction.pin),
                  ),
                if (has(ReviewAction.approve) && !variant.approved)
                  OutlinedButton(
                    onPressed: v.missingMedia
                        ? null
                        : _submit(ReviewAction.approve),
                    child: const Text('Approve privately'),
                  ),
                if (has(ReviewAction.export))
                  FilledButton.icon(
                    onPressed: v.missingMedia
                        ? null
                        : _submit(ReviewAction.export),
                    label: const Text('Export'),
                    icon: const Icon(Icons.file_download_outlined, size: 18),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final media =
          version.video != null ||
          version.slides.isNotEmpty ||
          version.covers.isNotEmpty;
      final landscape = box.maxWidth >= 680 && box.maxHeight < 355;
      final wide = (box.maxWidth >= 820 || landscape) && box.maxHeight >= 210;
      final inline = !wide && (!media || box.maxHeight < 355);
      if (inline && _player.currentState != null) {
        // Preserve the playhead when the phone keyboard hides the stage.
        _lastPosition = _player.currentState!.positionMs;
      }
      final panel = KeyedSubtree(
        key: _panelKey,
        child: _panel(inline: inline, media: media),
      );
      if (inline) return panel;
      final stage = ColoredBox(
        color: studioRail,
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: wide && !landscape ? 22 : 10,
            vertical: wide && !landscape ? 16 : 4,
          ),
          child: Column(
            children: [
              _versionBar(),
              const SizedBox(height: 6),
              Expanded(child: _preview()),
            ],
          ),
        ),
      );
      if (wide) {
        return Row(
          children: [
            Expanded(child: stage),
            SizedBox(
              width: (box.maxWidth * .37).clamp(landscape ? 310 : 360, 450),
              child: panel,
            ),
          ],
        );
      }
      return Column(
        children: [
          SizedBox(height: (box.maxHeight * .49).clamp(235, 425), child: stage),
          Expanded(child: panel),
        ],
      );
    },
  );
}
