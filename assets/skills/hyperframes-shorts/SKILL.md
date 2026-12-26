---
name: hyperframes-shorts
description: Render a private vertical video from approved shots and assets, then check it.
---

1. Read the shots with `ca_get_shots`. Every beat needs a visual, a duration and an approved asset.
2. Make the narration, then render to a new version. Never overwrite an earlier one.
3. Check length, picture size and sound with `ca_media_probe`, and look at frames from `ca_extract_frames`.
4. Compare the captions with the narration before calling the cut ready.

Return: The new private version, its length, size, sound and caption checks, and any fault found.

Limits: Stop when narration, shots or a licensed asset are missing, and name what is missing.
