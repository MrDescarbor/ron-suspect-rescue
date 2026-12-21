# Re-arrest experiment

> Historical record. The hotkeys and log lines below belonged to diagnostic builds and were removed from the script in the cleanup before merge.

Use single-player Quick Play with teammates holding out of sight. This diagnostic isolates the arrest flag from the surrender exit. It does not test automatic rescues or mission scoring.

1. Restrain a conscious, surrendered suspect. Wait until the arrest animation finishes.
2. Within three meters press Shift+F7 to inspect the target.
3. Press Shift+F5 once. This clears the arrest-complete flag while leaving surrender intact. It attempts to hide identified cuff components without destroying game actors. Visibility changes are experimental and may persist for the rest of the mission.
4. Check whether the original cuffs remain visible and whether the arrest prompt returns. Without switching targets, attempt to arrest the same suspect within 60 seconds. Verify that cuffs are visible again.
5. Compare the actor name in the trial and arrest records. An automatic flag reset can look like a successful arrest in the trace. Confirm the interaction and animation visually before declaring success.

The watcher samples changes every 250 ms for up to 240 intervals. An unrelated release replaces the active watcher. Restart the mission to discard test state.
