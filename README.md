# Suspect Rescue for Ready or Not

> How could a wily MLO veteran with more tricks up his sleeve than a street magician be stopped by a flimsy plastic zip tie?

He can't, as it turns out. This experimental UE4SS Lua mod lets suspects cut their restrained friends loose. The freed suspect then grabs the nearest gun lying around and goes back to being a problem.

**Experimental branch.** Expect rough edges. Back up your Commander saves before trying it there. In multiplayer, only the host needs the mod: suspects are simulated on the host, and joining players stay idle. Multiplayer and Commander mode are still being tested.

## What the suspects do now

1. **Spot a prisoner.** About twice a second, the mod looks for a cuffed suspect and a free one within 25 m who can see him, or within 15 m who can reach him unseen. If an officer within 10 m of either of them is visible to the helper, nobody tries anything.
2. **Walk over.** The helper only commits if the navmesh path really ends next to the prisoner on the same floor. Nobody gets stuck pacing under a balcony anymore. His own AI is paused on the way so he does not wander off to regroup, but he still gives up if he spots police or gets flashed.
3. **Cut him loose.** The helper stands still next to the prisoner for about two seconds, with his own AI paused. If he is interrupted, moved, or spotted by police, the attempt is called off.
4. **Get his head back in the game.** The freed suspect stands up, and the game rebuilds his combat brain.
5. **Grab a gun.** If a real, unowned weapon lies within 12 m, he walks over and picks it up. Otherwise he runs. From then on, the game's own AI decides whether he fights, hides or gives up again.

No guns are spawned or handed out, and nobody is teleported. The suspect only gets a weapon if he walks over and picks up one that was already lying there.

## Try it

1. Start with a working UE4SS installation. Testing used UE4SS 4.0.0 on Steam build 27084019.
2. Close the game. Copy the whole [RescueProbe](RescueProbe) folder to `ReadyOrNot/Binaries/Win64/ue4ss/Mods/`.
3. Start a Quick Play mission, solo or as the lobby host. Hot reload is off, so restart the game fully after updating the script.
4. Get a suspect to surrender and cuff him. Leave his weapon on the floor (do not collect it as evidence). Then pull back out of sight with a free suspect nearby.
5. Watch for the rescue, or check `UE4SS.log` for lines tagged `[RescueProbe]`.

| Key | Effect |
| --- | --- |
| Shift+F3 | Toggle automatic ally rescue for this mission (on by default). |
| Shift+F8 | Testing: release the surrendered, cuffed suspect within 3 m yourself, skipping the ally step. |

The script logs verbosely while `DEBUG` is `true` at the top of `main.lua` (the default during testing). Set it to `false` to keep only key events: selections, releases, pickups, combat restores, flight and a summary per release.

To uninstall, close the game and delete the RescueProbe folder.

## Under the hood

Ready or Not's AI is activity based. Each `SuspectController` holds a current activity, a queue, and a `SuspectCombatActivity` in its `CombatActivity` field. Most of the work was finding out which levers the game actually responds to.

### Releasing a prisoner

The release clears `bArrestComplete` and calls `SurrenderExit` with the **Default** exit type. The Gun and Knife exits make the suspect pull a gun out of nowhere, so they are not used. The visible zip cuffs are hidden. This only works on suspects who surrendered before they were cuffed.

### Getting from A to B

`FindPathToLocationSynchronously` returned empty paths from the capsule centre, which sits about 83 cm above the floor. Projecting both ends with `K2_ProjectPointToNavigation` fixed fleeing. Helpers have a related trap: `MoveToLocation` happily reports success for a target on another floor and then stops a few metres short. The mod now checks the complete path first: it must not be partial, and it must end within reach of the prisoner and level with him.

### Picking up a weapon

The game's own `PickupItemActivity` does the job. The mod creates it through `ActivityManager:CreateActivity`, points `PickupItem` at the nearest weapon on the floor with no owner, and hands it over with `GiveActivityTo`. The suspect walks over and equips that same object. `GiveActivityTo` can return true without the activity ever running, so the mod checks whether the suspect is getting closer, lets a running pickup finish, retries up to three times, and falls back to fleeing.

### Why freed suspects used to stand there like statues

Logging every suspect's combat field showed the cause. Surrendering keeps the `SuspectCombatActivity`. **Being cuffed destroys it**, and the game never builds a new one. Without it, a freed suspect would hold a gun, see the player, mark him as an enemy, and still do nothing. That includes ignoring officers who point guns at him.

What did not work:

| Attempt | Result |
| --- | --- |
| `Server_InstaStartFree` (the player's native free routine) | No effect on AI suspects. |
| Clearing `bStopDecisionMaking` | It was never set. |
| `AddActivity(GetCombatActivity())` | There is nothing to add: the field is empty. |
| Building a new `SuspectCombatActivity` through `ActivityManager` | It became the current activity, then the game thread hung. The activity probably skips native initialisation. |
| Caching the pre-arrest activity and adding it back | The object had already been destroyed (its name read `None` while `IsValid` still said true). The game crashed. |
| `OnAIFinishSpawning` on the existing controller | No combat activity appeared. |

What works: call `UnPossess` and then `Possess` with **the same controller** on the same pawn. Possession is where the game builds a combat activity, so a fresh, fully initialised `SuspectCombatActivity` appears straight away. The mod does this once the stand-up animation ends, before any pickup, so even an unarmed escapee has working instincts. After that, everything is native. In testing, one rebound suspect killed the player. Another picked up a G19, sized up a full SWAT team, and surrendered again.

Combat lifecycle measurements are in [docs/combat-lifecycle.md](docs/combat-lifecycle.md).

### Smaller lessons

- `IsSameFaction` sometimes returned false between suspects whose controllers report the same team. It is logged but no longer enforced.
- Native AI may walk a freed suspect a few metres on its own. This used to block the pickup decision for good.
- Scheduling with `ExecuteWithDelay` and then hopping to the game thread once failed with `Ref was not function`, and the watcher died silently. All timers now use `ExecuteInGameThreadWithDelay`.
- In UE4SS, `IsValid` can return true for a destroyed object. Check the name too.

## Known limits

- Suspects cuffed without surrendering first cannot be released yet.
- There is no cutting animation. The cuffs simply vanish.
- The mod follows one release at a time.
- In multiplayer, what joining players see (for example the hidden cuffs) has not been checked yet.
- Repeat arrests, scoring and mission completion are untested.

More notes: [ally rescue](docs/ally-rescue.md), [escape tests](docs/unarmed.md), [weapon source](docs/weapon-source.md), [re-arrest](docs/re-arrest.md).

## Reporting a test

Include the map, game build, UE4SS version, team positions and what happened to the original weapon. Share only the relevant `[RescueProbe]` log lines, with personal information removed.

This is an unofficial project. The repository contains only the mod script. UE4SS and the game are distributed separately by their respective maintainers.
