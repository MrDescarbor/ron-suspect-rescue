# Suspect Rescue for Ready or Not

An experimental UE4SS Lua mod for single-player missions. The goal is for suspects to free restrained allies, then have the freed suspect look for a dropped weapon.

**Experimental branch.** Shift+F8 releases a surrendered, restrained suspect within three meters. The suspect tries to recover a real unowned weapon within 12 meters or flee if no weapon is available. After pickup the probe can restore native combat by re-binding the original controller. See the [combat activity investigation](docs/combat-lifecycle.md) and [escape tests](docs/unarmed.md). For the experimental automatic mode, see the [ally rescue test](docs/ally-rescue.md).

## Try the probe

1. Start with a working UE4SS installation. The first test used UE4SS 4.0.0 and Steam build 27084019.
2. Close the game. Copy the entire [RescueProbe](RescueProbe) folder into the game directory under `ReadyOrNot/Binaries/Win64/ue4ss/Mods/`.
3. Start a single-player Quick Play mission. Avoid Commander saves while scoring and arrest bookkeeping remain untested.
4. Restrain a conscious suspect who has surrendered. Leave their dropped weapon on the ground and order teammates to hold out of sight.
5. Automatic rescues start enabled. Withdraw from view and leave a free ally nearby. **Shift+F3** toggles scanning for this mission. For a separate manual test, stand within three meters, press **Shift+F8** once, then back away. Watch for about 30 seconds. The suspect may become hostile immediately.
6. Check `UE4SS.log` for lines tagged `[RescueProbe]`. To uninstall, close the game and remove only the RescueProbe folder.

## What happened in the first test?

On Wet Market, the game reported both arrest and surrender as cleared at 1, 4 and 8 seconds. The tester initially interpreted the movement as raising a gun. Runtime enum inspection later identified the selected exit as Knife (3). A restraint animation followed and the arrest flag was set again at 15 and 25 seconds.

No equipped weapon or nearby pickup appeared in the samples, and the fire hook recorded no shot from the suspect. See the [weapon tracing protocol](docs/weapon-source.md) for the Shift+F7 baseline and controlled comparison. The test does not establish where the gun came from or whether the suspect could fire.

## Where the gun comes from

In two forced Gun trials, the native fake surrender path equipped a different sidearm by 800 ms. See the [results and limits](docs/weapon-source.md#results-on-build-27084019). The earlier diagnostic branch used Shift+F6 to force this path. Shift+F8 now requests Default (1).

## Road to the first playable build

- Check weapon identity, pickup range and escape behavior across maps.
- Let an unrestrained suspect approach a visible ally and perform an interruptible rescue.
- Verify that the freed suspect can reach a weapon, equip it and fire. Test the unarmed case with all evidence secured.
- Check repeat arrests, scoring and mission completion before packaging a public build.

## Reporting a test

Include the map, game build, UE4SS version, team positioning and what happened to the original weapon. Share only relevant probe lines with personal information removed.

This is an unofficial project. The repository contains the mod script only. UE4SS and game files are distributed separately by their respective maintainers.
