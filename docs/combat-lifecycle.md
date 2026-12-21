# Combat activity lifecycle

> Historical record. The hotkeys and log lines below belonged to diagnostic builds and were removed from the script in the cleanup before merge.


Single-player investigation on Steam build 27084019, UE4SS 4.0.0. These observations describe the controller field. A missing reference does not establish when the engine destroyed the underlying object.

| Trial | Surrender complete to first missing activity | At first loss | Later observation |
| --- | ---: | --- | --- |
| 1 | 6.36 s | Being arrested, arrest incomplete | Arrest completed 4.83 s later. Picked up a G19, no activity. |
| 2 | 9.21 s | Being arrested, arrest incomplete | Arrest completed 5.62 s later. Picked up a G19, no activity. |
| 3 | 18.36 s | Being arrested, arrest incomplete | Binding ended 0.76 s later without a completed arrest. Activity remained absent. |

The same controller retained its combat activity through weapon drop and completed surrender. All three losses coincided with the first 250 ms sample showing an arrest in progress. The registered arrest hooks did not bracket the native arrest transitions in these runs. The samples identify the stage, not the exact native instruction.

In trial 2, calling OnAIFinishSpawning on the existing controller after pickup did not restore combat at 0.5, 2 or 5 seconds. Do not restore a stale pointer or enqueue a Lua-created combat activity. Both caused failures in earlier experiments.

## Restoring native combat

In the next mission, two more binding attempts showed the same loss. A separate suspect who surrendered but was never cuffed retained the same combat activity through surrender, self-release and pickup.

For the armed rebind test, a suspect retrieved the same Python revolver he had dropped, 2.56 m away. The original controller had no combat activity after pickup. Calling UnPossess and then Possess on that same controller and pawn immediately produced a new SuspectCombatActivity. After 0.5 seconds the controller tracked the player. The tester reported that the suspect killed the player. The diagnostic fire listener ended roughly four seconds after the manual rebind without recording a shot, so this observation is from gameplay.

The automatic build waits 1.2 seconds after pickup. It checks the selected weapon's identity, the controller, the suspect's current state and the activity queue. A busy controller gets up to five additional checks, each 500 ms apart. The script attempts at most one rebind per pickup trial. Only the game creates the new activity and decides whom to engage.

In the first automatic trial, the same Python revolver was recovered from 53 cm away. The first rebind attempt restored a new combat activity. The controller tracked the player at 0.5 seconds. The 30-second trace did not record a shot. Combat restoration does not guarantee a decision to shoot.

## Testing

Use Shift+F8 once in offline Quick Play. Keep the suspect and a loose gun close together. Watch for pickup completion, COMBAT GAINED, the auto combat result and an equipped-weapon fire event. Verify visually which actor fires. Test a second encounter with all nearby guns secured. No controller rebind should occur on the escape path.

The experimental controller hotkeys from earlier builds are disabled. The probe tracks one released suspect at a time. Starting another release replaces the active trial.
