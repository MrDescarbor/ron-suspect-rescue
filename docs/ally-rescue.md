# Ally rescue field test

The automatic rescue experiment is on by default in standalone play. Press **Shift+F3** in a single-player Quick Play mission to toggle it. The toggle is logged in UE4SS.log. There is no on-screen indicator yet. A new playable pawn enables rescue again. Spectating preserves the toggle and active rescue. The camera is excluded from the guard list. **Shift+F8 bypasses the ally requirement** and should be avoided when validating this feature.

## Test setup

Restrain a conscious suspect after a full surrender. Leave a loose weapon close to them for the armed test or secure all nearby weapons to test escape. Leave another free suspect in the area and withdraw the team behind cover. Check for the following events in the log.

| Message | Meaning |
| --- | --- |
| ALLY ON | A manual toggle enabled the scanner. A new session also logs its initial state. |
| ALLY idle | No pair passed selection. The reason describes one rejected candidate. |
| ALLY selected | A free suspect has a visible, restrained ally in range. |
| ALLY route | The controller received a navigation request. This does not establish arrival. |
| ALLY assisting | The pair is close enough to start the timer. |
| ALLY end | The attempt ended. Check the reason and subsequent release log. |
| unarmed Default exit accepted | The game accepted the release. |
| auto combat | Result of trying to restore combat after a real weapon pickup. |

## Current limits

The scanner runs about twice per second. It selects one pair within 15 m. `IsSameFaction` is logged with both controller teams but no longer enforced: it returned false for suspects on the same team. The helper needs line of sight when selected, and a complete navmesh path that ends within reach of the prisoner and level with him. Pairs without such a path log `no path` and cool down. Sight may break while walking. Once the helper is next to the prisoner, he is stopped and his decision making is paused. He must stay within about 2.1 m horizontally and 1.1 m vertically for four seconds. His decision making is restored when the attempt ends. The attempt is interrupted when the helper becomes ineligible, loses sight during the assist, the target is moved, the walk takes more than 20 seconds, or an officer within 10 m of either suspect is visible to the helper. A 12-second pair cooldown follows an attempt. The probe tracks one release at a time, including the follow-up observation window.

After the release, the freed suspect is re-possessed by his own controller once the stand-up ends. This gives him a native combat activity before any pickup. Native movement after the release no longer blocks the pickup decision.

There is no cutting animation yet. The mod hides the visible restraints at release. An interrupted or rejected release does not count as a rescue.
