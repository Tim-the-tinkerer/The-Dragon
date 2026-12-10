# Dragonscore

A Mac window that scrambles a MIDI file with the Heighway dragon, then writes a MIDI file you can play.

The curve is the same transposition as Dragon Curve, Dragonfold, Dragonscale, and Dragonreel. The script it follows is `~/SynologyDrive/Python_Scripts/dragon_curve/dragon_curve.py`. There, letters are laid on the paperfold and read back in page order. Here, notes take those places. The notes stay the notes. Only their places change.

A player plays the scramble. Restore, with the same phrase, puts every note back. The phrase is not stored in the file.

This is a rearrangement. It is not a substitute for FileVault. See `SECURITY.md`.

## Build

Dragonscore is the Score section of The Dragon 1.1.0. Its source is `Sources/Dragonscore`.

```bash
cd "/Users/timbestler/Apps-fun and interesting/The Dragon"
./build-app.sh
```

## Window

The curve on the left is the pass you are looking at. North is up. The dot is where the pen starts. The arrows step through the passes. The picture draws at most 4,096 segments of that pass. Under it, the piano roll is the score you are hearing.

The window opens on a two-bar tune, so Play works before you drop a file. Drop a `.mid`, `.midi`, or `.kar` anywhere. Format 0 and format 1 are read. Format 2, a set of separate sequences, is refused. SMPTE time is refused.

**Phrase** is case sensitive. Leave it empty for the plain curve. **Passes** is Automatic or 1 through 7. Automatic is one pass with an empty phrase, and 4 to 7 when there is a phrase. `paper` is 7. `Dragon_Curves` is 6.

**Note** gives each channel its own dragon. Channel 1 walks the phrase. Channel 2 walks the same passes with the fold turned over, and the channels alternate. A note stays on its channel. The rhythm of that channel stays. The pitches move. **Tick** moves every note that starts on one tick together, so a chord stays a chord. **Span** moves a short stretch of the score together. Eighth, quarter, half, and bar follow the file. Bar uses the meter at the start. A remainder shorter than one span stays at the end, so the fold can be undone. **Split** sends the pitches down the phrase and the durations down the mirror. The attacks stay, so each channel keeps its rhythm. Velocity walks with the pitch. The release walks with the duration. **All** runs note, then tick, then span, on the same passes. The span is measured after the note and the tick have moved. Restore undoes the span, then the tick, then the note. Channel 10 is the drum kit. **Leave the kit** is on for Note, Split, and All, so those hits stay on their attacks. Turn it off and the kit walks with the other channels. Tick and Span still move the kit in time.

**Reverse right turns** is off. Turn it on and a span plays from its far end when that step of the curve turns right. Each note keeps its length. A left turn plays forward. The note records the switch. It does not record the phrase.

**Walk the pedal** is off. Turn it on for Span or All and sustain, expression, and pitch bend that sit inside a span move with that span. The rest of the messages stay where they are. `--walk-pedal` is the same switch.

Tempo, the meter, program changes, and the other messages stay where they are. The notes move.

Fold is ⌘F. Restore is ⌘D. Export Folded MIDI is ⌘E. Save Plain MIDI is ⌘S. Open is ⌘O. Back to the tune is ⌘K. Space plays and stops, unless the phrase field is focused.

Volume is playback only. The file is written at full level. The original is never replaced. `tune.mid` is offered as `tune.dragon.mid`. A restored score is offered as `tune.restored.mid`.

**Write the fold note** is on. The note is a sequencer-specific message at the start of the first track. Players that do not know it still play the file. The note records the unit, the span, the pass count, whether a phrase was used, and whether the phrase chose the pass count. It does not record the phrase. When a fold lays one note over another of the same pitch, the note also records which release belongs to which attack, so opening the file again still shows the lengths that were folded. See `FORMAT.md`.

Turn the note off and the file is ordinary MIDI. Open that file, turn on **Treat as folded**, set the same phrase and settings, and Restore.

A wrong phrase still produces a score. It is not the original. Fold Again, in the File menu, folds the scramble a second time. Restore undoes only the last fold.

## Command line

```bash
TheDragon score --demo --out ~/Desktop/tune.dragon.mid
TheDragon score --input tune.mid --key paper --passes 4 --span quarter --out ~/Desktop/tune.dragon.mid
TheDragon score --restore --input ~/Desktop/tune.dragon.mid --key paper --out ~/Desktop/tune.mid
TheDragon score --self-test
```

`--out` replaces a file already at that path. It refuses to replace the input. `--plain` leaves the fold note out. `--unit` is `note`, `tick`, `span`, `all`, or `split`. Note, split, and all leave channel 10 on its attacks unless you pass `--fold-kit`.

`Hello` with no phrase is `olleH` in the text curve this engine copies. `paper` is `loeHl`. The score uses that same plan.

## Tests

`TheDragon score --self-test` checks the paperfolding turns, the text vectors above, a note fold, a tick fold, a span fold with a short tail, All, Split, channel 10 left in place, a right turn, a MIDI file a player can open, a tampered note, overlapping notes of one pitch, and a command-line round trip.
