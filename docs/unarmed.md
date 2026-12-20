# Unarmed release test

This branch replaces the gun experiment and the random exit. Shift+F6 is unbound. Shift+F8 requests only the verified Default enum value (1). It refuses targets who are not surrendered, already hold an item, or lack a controller. Shift+F5 still preserves surrender.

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
