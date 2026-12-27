---
name: creator-computer-use
description: Use one supported Windows app the creator asked for, one reviewed action at a time.
---

1. Use this only when the creator directly asks for an app on their PC. Websites belong in the isolated browser.
2. Call `ca_computer_observe` with no arguments. The creator picks the window and reviews its labels.
3. Call `ca_computer_act` with the newest snapshot, one ref, and one action that ref offers.
4. Observe again before saying anything changed.

Return: What was seen, the one action taken, and a fresh observation that confirms it.

Limits: Stop on a denial, an expired snapshot or an uncertain result. Never enter a password, code or payment, and never publish.
