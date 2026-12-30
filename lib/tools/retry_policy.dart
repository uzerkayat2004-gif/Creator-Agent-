import 'dart:io';

/// What may happen when a request is tried again after a tool already ran, or
/// started to run, in an earlier attempt of the same request.
enum RetryPolicy {
  /// Reading again is harmless and gives a fresher answer.
  free,

  /// Changes something. A finished one is reused, and one that was cut off is
  /// held until evidence or the creator settles it.
  once,

  /// Changes nothing outside its own output file but costs time or quota. A
  /// finished one is reused while its file is still there, otherwise redone.
  reuseResult,
}

/// Every tool states its policy here, whatever its category. A tool that is
/// not listed is treated as [RetryPolicy.once].
const retryPolicies = <String, RetryPolicy>{
  'ca_list_tools': RetryPolicy.free,
  'ca_list_projects': RetryPolicy.free,
  'ca_find_project': RetryPolicy.free,
  'ca_read_project_thread': RetryPolicy.free,
  'ca_list_tasks': RetryPolicy.free,
  'ca_get_brief': RetryPolicy.free,
  'ca_get_metrics': RetryPolicy.free,
  'ca_list_recent_drafts': RetryPolicy.free,
  'ca_memory_search': RetryPolicy.free,
  'ca_list_approvals': RetryPolicy.free,
  'ca_get_shots': RetryPolicy.free,
  'ca_media_probe': RetryPolicy.free,
  'ca_list_shared_folder': RetryPolicy.free,
  'ca_list_project_files': RetryPolicy.free,
  'ca_read_project_file': RetryPolicy.free,
  'ca_read_pdf': RetryPolicy.free,
  'ca_create_project': RetryPolicy.once,
  'ca_state_goal': RetryPolicy.once,
  'ca_add_milestone': RetryPolicy.once,
  'ca_toggle_milestone': RetryPolicy.once,
  'ca_add_task': RetryPolicy.once,
  'ca_complete_task': RetryPolicy.once,
  'ca_reschedule_task': RetryPolicy.once,
  'ca_record_draft': RetryPolicy.once,
  'ca_revise_draft': RetryPolicy.once,
  'ca_memory_save': RetryPolicy.once,
  'ca_request_approval': RetryPolicy.once,
  'ca_add_source': RetryPolicy.once,
  'ca_propose_sources': RetryPolicy.once,
  'ca_set_shots': RetryPolicy.once,
  'ca_add_experiment': RetryPolicy.once,
  'ca_copy_shared_file': RetryPolicy.once,
  'ca_write_project_file': RetryPolicy.once,
  'ca_delegate_to_role': RetryPolicy.once,
  // Searches and page reads: the answer may have changed, so ask again.
  'ca_web_search': RetryPolicy.free,
  'ca_web_fetch': RetryPolicy.free,
  'ca_youtube_search': RetryPolicy.free,
  'ca_youtube_channel': RetryPolicy.free,
  'ca_youtube_transcript': RetryPolicy.free,
  'ca_x_search': RetryPolicy.free,
  'ca_reddit_search': RetryPolicy.free,
  'ca_feed_fetch': RetryPolicy.free,
  'ca_social_search': RetryPolicy.free,
  'ca_social_post': RetryPolicy.free,
  'ca_social_comments': RetryPolicy.free,
  'ca_social_channel': RetryPolicy.free,
  'ca_social_channel_posts': RetryPolicy.free,
  'ca_social_transcript': RetryPolicy.free,
  'ca_media_search': RetryPolicy.free,
  'ca_github_activity': RetryPolicy.free,
  // Downloads and generated media: slow or metered, and the file is the proof.
  'ca_download_asset': RetryPolicy.reuseResult,
  'ca_tts_generate': RetryPolicy.reuseResult,
  'ca_transcribe_audio': RetryPolicy.reuseResult,
  'ca_extract_frames': RetryPolicy.reuseResult,
  'ca_timeline': RetryPolicy.free,
  'ca_analyze_footage': RetryPolicy.free,
  'ca_visuals': RetryPolicy.once,
  'ca_generate_cover': RetryPolicy.reuseResult,
  'ca_render_hyperframes': RetryPolicy.reuseResult,
  'ca_scaffold_remotion': RetryPolicy.reuseResult,
  'ca_assemble_timeline': RetryPolicy.reuseResult,
  'ca_video_edit': RetryPolicy.reuseResult,
  'ca_render_diagram': RetryPolicy.reuseResult,
  // Looking at the screen or a page is repeated. Acting on it is not.
  'ca_computer_observe': RetryPolicy.free,
  'ca_computer_act': RetryPolicy.once,
  'ca_browser_open': RetryPolicy.free,
  'ca_browser_snapshot': RetryPolicy.free,
  'ca_browser_tabs': RetryPolicy.free,
  'ca_sign_in_request': RetryPolicy.free,
  'ca_browser_act': RetryPolicy.once,
};

RetryPolicy retryPolicyFor(String tool) =>
    retryPolicies[tool] ?? RetryPolicy.once;

/// Changes that live only in the saved workspace and are written by the same
/// save that carries the step's mark (see `openSteps`). After a restart the
/// mark alone tells whether such a change was saved.
const savedWithWorkspace = <String>{
  'ca_create_project',
  'ca_add_milestone',
  'ca_toggle_milestone',
  'ca_add_task',
  'ca_complete_task',
  'ca_reschedule_task',
  'ca_record_draft',
  'ca_revise_draft',
  'ca_memory_save',
  'ca_request_approval',
  'ca_add_source',
  'ca_propose_sources',
  'ca_set_shots',
  'ca_add_experiment',
};

/// The workspace key that holds the marks of steps now changing the workspace.
const openStepsKey = 'openSteps';

/// The files or folders a tool result says it produced.
List<String> artifactPaths(Map result) => [
  for (final key in const ['path', 'srtPath', 'projectDir', 'outputPath', 'inventoryPath', 'shotSheetPath'])
    if (result[key] case final String v when v.trim().isNotEmpty) v,
];

/// The first produced file that is no longer on disk, or null.
String? missingArtifact(Map result) {
  for (final path in artifactPaths(result)) {
    if (FileSystemEntity.typeSync(path) == FileSystemEntityType.notFound) {
      return path;
    }
  }
  return null;
}
