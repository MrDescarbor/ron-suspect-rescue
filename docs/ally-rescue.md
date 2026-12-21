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

The scanner runs about twice per second. It selects one same-faction pair within 15 m. The helper needs line of sight and must stay within 1.5 m horizontally and 1.1 m vertically for at least four seconds. The attempt is interrupted when the helper becomes ineligible, sight breaks, the target is moved, or an officer within 10 m of either suspect is visible to the helper. A 12-second pair cooldown follows an attempt. The probe tracks one release at a time, including the follow-up observation window.

There is no cutting animation yet. The mod hides the visible restraints at release. Cancelling stops the release timer but does not forcibly stop an existing movement order. An interrupted or rejected release does not count as a rescue.
