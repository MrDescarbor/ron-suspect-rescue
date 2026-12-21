# Weapon source investigation

> Historical record. The hotkeys and log lines below belonged to diagnostic builds and were removed from the script in the cleanup before merge.

## What the first run established

Steam build 27084019 exposes the following values through the runtime ESurrenderExitType enum.

| Value | Name |
| --- | --- |
| 0 | None |
| 1 | Default |
| 2 | Gun |
| 3 | Knife |

The original Wet Market log recorded mode 3. The game selected the knife branch. The first equipped-weapon sample came one second later, after SWAT had already reacted. The object in the animation was never identified in that run.

## Reproduction

Use single-player Quick Play. Keep teammates out of sight and avoid nearby loose weapons from other encounters. Stand within three meters of a conscious restrained suspect.

1. Press **Shift+F7** to record nearby actors without changing the arrest state.
2. Leave the original gun in place for trial A. For trial B, secure the original gun after the baseline and before release. Record whether anyone else collects evidence.
3. Press **Shift+F8** once, back away and observe the suspect's hands and the original gun. Allow 25 seconds before another release. A new release replaces the previous sampling window.
4. Compare trials with the same exit mode. Repeat until the Gun branch is observed. A knife trial alone cannot establish gun behavior.

## Reading the trace

Filter UE4SS.log for [RescueProbe]. Match the target actor name to OnItemEquipped events before restraint and after release. Check the item identity against nearby world actors, ownership, evidence state and the fire event. Distances are measured from the suspect in centimeters. Sample times are requested delays from scheduling, not frame-accurate timestamps.

An unchanged gun on the floor while a second weapon fires rules out picking up that object directly. A different actor name alone cannot distinguish a newly spawned weapon from a conversion of a pickup into an inventory item. A missing actor can reflect distance, actor destruction, collection or a different class. A successful exit is not proof of a shot.

## Forced branch test

**Shift+F6** requests the Gun exit directly on the diagnostic branch. Use this in place of Shift+F8 on a fresh target. The key bypasses the native choice of exit type. It does not create a weapon or call a pickup function. This test shows what the Gun path can do, not how often the game chooses it.

For each trial the script indexes BaseWeapon names and owners immediately before release. On equipment and firing events, ownerBefore reports the previous owner, a dash for an existing unowned actor, or untracked for an object absent from the index. An untracked object alone does not prove a spawn.

## Natural exit observations

Three subsequent targets originally carried a Makarov, a P250 and a Makarov respectively. All selected None. The original P250 remained unowned 75 cm from the second target. No equip or fire event from any of the three targets was observed during the 25-second windows. The first target retained visible cuffs and could not be arrested again. See issue #4.

## Results on build 27084019

The native Gun exit supplied a separate sidearm in both forced trials. The tester reported securing the original guns in both encounters. The world snapshots show different timing, so these trials should not be treated as a matched comparison of leaving versus collecting evidence.

| Trial | Original weapon | World observation | Equipped by the 800 ms sample |
| --- | --- | --- | --- |
| A | Makarov | Original still unowned 94 cm away at release and 101 cm away at 500 ms. Collected evidence appeared by 2 s. | G19 |
| B | UZI | Original absent nearby at release. Collected evidence 126 cm away. A separate loose Makarov stayed over 17 m away through 2 s. | Makarov with a different actor name from the loose one |

In both trials the fake surrender flag was true at 50 ms and 800 ms. The equipment event identified a weapon absent from the pre-release BaseWeapon index. No sample showed the pickup flag. Both suspects still had the new pistol at 25 seconds. No target fire event was captured.

The native Gun branch can arm a suspect independently of the original dropped gun. The trace cannot distinguish an internal backup inventory entry materialized on demand from a newly generated sidearm. It does not demonstrate a successful shot or measure the probability of a natural Gun exit.

For issue #3, keep Gun out of the rescue path. Require an eligible world weapon, check its identity and ownership at pickup, and test the unarmed case separately. Do not assume None restores normal AI behavior. The restraint and re-arrest problems in issue #4 remain open.
