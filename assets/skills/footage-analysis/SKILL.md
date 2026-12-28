---
name: footage-analysis
description: Compare project footage using measured evidence and return a private, non-rendered edit plan.
---

1. Use the active project and content item. List its files if needed; send only project-relative media and supplied SRT paths to `ca_analyze_footage`. Never guess a path or send a private clip to a remote tool.
2. Group alternate takes by the same shot role. Give the required beats in order. Only mark creator ownership or other edit rights when the creator or primary documentation confirms it. Set `analyzeOnly` for a review, pacing question or rough plan. Treat its result as a plan, not an edited video.
3. Cite the asset, source times and evidence reference for each recommendation. Compare what is reusable and identify silence, over-loud audio, black frames and caption conflicts. A scene-change score does not identify a subject or prove an emotion.
4. Ask for only the missing coverage or a corrected source. Retry measurements when the input changes, retaining valid work. Do not infer spoken words or the creator's reaction without evidence.

Return: The best usable take and alternatives, timecoded exclusions, uncertain observations and links to the private plan and shot sheet. Never render on an analyze-only turn.
