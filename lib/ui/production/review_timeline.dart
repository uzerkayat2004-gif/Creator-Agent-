import '../../data/workspace.dart';
import 'review.dart';

/// Adapt synchronous TimelineStore method tear-offs without importing a
/// second copy of the production model. Only the main cut owns its cursor.
abstract interface class ReviewTimelineStore {
  Data? read(ReviewScope scope, [int? version]);
  int? pinned(String itemId);
  ReviewResult apply(ReviewCommand command);
}

class TimelineBinding<T extends Object> implements ReviewTimelineStore {
  TimelineBinding({
    required this.load,
    required this.toJson,
    required this.parse,
    required this.save,
    required this.versions,
    required this.undo,
    required this.redo,
    required this.pin,
    required this.readPin,
  });

  final T? Function(String, [int?]) load;
  final Data Function(T) toJson;
  final ({T? timeline, String? question}) Function(T, String) parse;
  final T Function(T) save;
  final List<int> Function(String) versions;
  final T? Function(String) undo, redo;
  final void Function(String, int?) pin;
  final int? Function(String) readPin;

  @override
  int? pinned(String itemId) => readPin(itemId);

  Data _checked(ReviewScope scope, T value, [int? version]) {
    final json = toJson(value);
    if (json['projectId'] != scope.projectId ||
        json['itemId'] != scope.itemId ||
        json['schema'] != 'creator-timeline' ||
        json['schemaVersion'] != 1 ||
        json['version'] is! int ||
        (version != null && json['version'] != version)) {
      throw StateError('Timeline mismatch');
    }
    return json;
  }

  @override
  Data? read(ReviewScope scope, [int? version]) {
    final value = load(scope.itemId, version);
    return value == null ? null : _checked(scope, value, version);
  }

  @override
  ReviewResult apply(ReviewCommand command) {
    final scope = command.scope;
    final item = scope.itemId;
    final current = load(item);
    final number = command.variant!.current.number;
    if (current == null || !versions(item).contains(number)) {
      throw StateError('Cut unavailable');
    }
    _checked(scope, current, number);
    switch (command.action) {
      case ReviewAction.pin:
        pin(item, number);
        if (pinned(item) != number) throw StateError('Pin failed');
        return const ReviewResult(message: 'Pinned this cut.');
      case ReviewAction.revise:
        final result = parse(current, command.text);
        if (result.question case final question? when question.isNotEmpty) {
          return ReviewResult(question: question);
        }
        final next = result.timeline;
        if (next == null) {
          return const ReviewResult(question: 'Which part should change?');
        }
        _checked(scope, next);
        final saved = _checked(scope, save(next));
        if (saved['version'] == number ||
            read(scope)?['version'] != saved['version']) {
          throw StateError('Revision unavailable');
        }
        return const ReviewResult(
          message: 'Saved the edit. A new preview is needed.',
        );
      case ReviewAction.undo:
      case ReviewAction.redo:
        final back = command.action == ReviewAction.undo;
        final next = back ? undo(item) : redo(item);
        if (next == null) {
          return ReviewResult(
            message: back ? 'Nothing to undo.' : 'Nothing to redo.',
          );
        }
        if (_checked(scope, next)['version'] != read(scope)?['version']) {
          throw StateError('Cut changed');
        }
        return ReviewResult(
          message: back ? 'Undid the edit.' : 'Restored the edit.',
        );
      default:
        throw StateError('Use the destination review');
    }
  }
}
