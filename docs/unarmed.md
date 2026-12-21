# Unarmed release test

> Historical record. The hotkeys and log lines below belonged to diagnostic builds and were removed from the script in the cleanup before merge.

This branch replaces the gun experiment and the random exit. Shift+F6 runs the observation-only native free test described below. Shift+F8 requests only the verified Default enum value (1). It refuses targets who are not surrendered, already hold an item, or lack a controller. Shift+F5 still preserves surrender.

## Test in single-player Quick Play

1. Have teammates hold out of sight. Restrain a conscious suspect who surrendered while standing or kneeling. Secure nearby weapons.
2. Stand within three meters, face an open route behind the suspect and press Shift+F8 once.
3. Back away without issuing commands for about 30 seconds. Observe whether the suspect gets up, walks, runs, stays still, surrenders again or draws anything.
4. After observing movement, approach within 10 meters of the last released unarmed suspect. Shift+F4 requests surrender and starts a 60-second re-arrest observation. It can be used after the movement window ends. Attempt a normal arrest after the surrender animation finishes.
5. Filter UE4SS.log for RescueProbe. Record any equipment events, firing events, motion samples, route requests and errors. Report visible cuffs separately.

## Interpreting the trace

The probe measures horizontal displacement in centimeters, not distance traveled along the path. Ticks are scheduled at 100 ms intervals and can run late. If the suspect is still within one meter of the starting point at ticks 20, 50 or 80, the probe searches for a navigation path leading away from the player. It tests long and short routes and can sample reachable points. If the controller rejects a verified route, the probe tries bounded movement input along its waypoints. Requests stop after a new surrender, arrest or observed equipment change. A movement request is not proof that the character moved.

Movement before a route request and movement following one are distinct results. Displacement can also be caused by a stun, collision or ragdoll. Check the visual behavior. The script never grants a weapon. It monitors native equipment changes but does not intercept later game inventory decisions.

## Initial results

The None trial produced a standing, empty-handed suspect with visible restraints. The first 15 seconds showed at most 8 cm of horizontal displacement. Peak displacement over the entire window was 53 cm. No equipment or fire event was observed.

The first Default trial also produced a stationary, visibly cuffed suspect. Both direct destination requests returned 0. A manual Shift+F4 request restored surrender. Maximum displacement was 17 cm, with no weapon or fire observed. The current navigation experiment checks the path before issuing a request.

## Navigation fix

Per-candidate logging showed that every `FindPathToLocationSynchronously` query returned an empty path (length -1), even toward points returned by `K2_GetRandomReachablePointInRadius`. A control matrix isolated the cause: queries starting at the actor location (the capsule center, about 83 cm above the floor) failed, while the same query from the point projected onto the navmesh returned a 7-point, 7 m path. Queries from the player's actor location failed the same way. The probe now projects both the start and every destination with `K2_ProjectPointToNavigation` before pathfinding, and refuses to plan if the suspect is off the navmesh.

After the fix, a Default release on build 27084019 found a 6-point path (788 cm) leading away from the player. `MoveToLocation` returned 2 (request successful) and the suspect ran 671 cm within about three seconds, then stopped at the destination. The bounded steering fallback was not needed. No equipment or fire event was observed. The suspect stays idle after reaching the destination; native AI does not take over.

In one earlier trial the native AI issued its own short move (move status 3) about five seconds after release and the suspect walked about 2 m. Other trials stayed idle.

## Other observations

- Suspects restrained without surrendering (`surrender=false`) are refused by Shift+F8.
- After a release followed by a Shift+F4 re-arrest, `CanExitSurrender` returned false, so the same suspect could not be released again.
- Each release and re-arrest cycle leaves the hidden zip cuff actor attached alongside the new one.

## Native free test (Shift+F6)

Shift+F6 calls `PlayerCharacter:Server_InstaStartFree(target)` on the nearest restrained suspect within three meters and then only observes, without issuing movement. On build 27084019 the call returned without error but the suspect stayed arrested and surrendered with visible cuffs, and no free feed event fired. The native free routine does not appear to apply to AI suspects.
