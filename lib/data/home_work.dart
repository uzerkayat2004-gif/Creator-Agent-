part of 'workspace.dart';

/// Private files and jobs for work started in Main Chat. It is stored in the
/// shape of a project so items, versions and jobs work the same way, but it is
/// never one: no list, count, picker or name match includes it.
extension HomeWork on Workspace {
  static const id = 'home-work';

  static bool isHome(Object? project) =>
      project is Map ? project['id'] == id : project == id;

  Data? get homeWorkIfAny => data['homeWork'] as Data?;

  Data get homeWork {
    final saved = homeWorkIfAny;
    if (saved != null) return saved;
    final made = <String, dynamic>{
      'id': id,
      'name': 'Main Chat',
      'goal': '',
      'kind': 1,
      'team': [...teams[1]],
      'steps': <Data>[],
      'at': now(),
      'closed': false,
    };
    Workspace.initializeProjectPolicy(made);
    data['homeWork'] = made;
    return made;
  }
}
