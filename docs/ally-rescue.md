# Ally rescue field test

The automatic rescue experiment is on by default wherever the game simulates AI: solo play or the lobby host. Joining players stay idle. Press **Shift+F3** to toggle it. The toggle is logged in UE4SS.log. There is no on-screen indicator yet. A new playable pawn enables rescue again. Spectating preserves the toggle and active rescue. The camera is excluded from the guard list. Every player character and AI officer counts as a witness. **Shift+F8 bypasses the ally requirement** and should be avoided when validating this feature.

## Test setup

Restrain a conscious suspect after a full surrender. Leave a loose weapon close to them for the armed test or secure all nearby weapons to test escape. Leave another free suspect in the area and withdraw the team behind cover. Check for the following events in the log.

| Message | Meaning |
| --- | --- |
| ally rescue ON / OFF | Shift+F3 toggled the scanner. |
| debug ally idle | No pair passed selection. The reason names one rejected pair (debug log only). |
| ally ... selected | A free suspect has a visible, reachable, restrained ally in range. |
| ally unreachable | The navmesh path fails the checks; the attempt ends. |
| ally ... assisting | The pair is close enough to start the timer. |
| ally ... (reason) | The attempt ended, for example `releasing`, `police`, `helper stunned`, `prisoner moved 120cm`. |
| released | The game accepted the Default stand-up; the number of hidden cuff parts follows. |
| combat after release | Result of the same-controller re-possess after the stand-up. |
| pickup / picked up | A real loose weapon was handed to the native pickup activity, then equipped. |
| fleeing | No loose weapon within 12 m; the result of the flee move request. |
| done | Summary 30 seconds after release: distance moved, armed, fired, surrendered. |

## Current limits

The scanner runs about twice per second. It selects one pair within 25 m. `IsSameFaction` is logged with both controller teams but no longer enforced: it returned false for suspects on the same team. Beyond 15 m the helper needs line of sight when selected; within 15 m a reachable ally counts even unseen, as if heard. Either way he needs a complete navmesh path that ends within reach of the prisoner and level with him. Pairs without such a path log `no path` and cool down. Sight may break while walking. The helper's decision making is paused from the first step, so his own regroup or cover moves no longer pull him away; if his current activity still drags him 1.5 m past his closest point, he is stopped and sent again. Once he is next to the prisoner, he is stopped on every tick; sight is no longer checked. He must stay within about 2.1 m horizontally and 1.1 m vertically for two seconds. His decision making is restored when the attempt ends. The attempt is interrupted when the helper becomes ineligible, the target is moved more than 1.5 m, the walk takes more than 30 seconds, or an officer within 10 m of either suspect is visible to the helper. A 12-second pair cooldown follows an attempt. The probe tracks one release at a time, including the follow-up observation window.

After the release, the freed suspect is re-possessed by his own controller once the stand-up ends. This gives him a native combat activity before any pickup. Native movement after the release no longer blocks the pickup decision.

There is no cutting animation yet. The mod hides the visible restraints at release. An interrupted or rejected release does not count as a rescue.
