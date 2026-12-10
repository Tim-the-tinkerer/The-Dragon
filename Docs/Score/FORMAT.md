# Dragonscore MIDI

A folded export is an ordinary Standard MIDI File, format 0 or 1. The notes are the scrambled notes. A player reads the tracks and plays them.

The fold note is a sequencer-specific meta event, `FF 7F`, on the first track at tick 0. The phrase is not in it. Players that do not know the event skip it.

```
MThd
MTrk
  FF 7F  len  "dsc1" and the bytes that follow it
  …the rest of the score
```

Version 1 is 28 bytes, little-endian. Version 2 begins with those same 28:

| Offset | Size | Field |
| --- | --- | --- |
| 0 | 4 | Magic `dsc1`. |
| 4 | 1 | Version. 1 is this table alone. 2 adds the pairing table below. |
| 5 | 1 | Unit. 1 note, 2 tick, 3 span, 4 all, 5 split. |
| 6 | 1 | Passes, 1 through 7. |
| 7 | 1 | Flags. Bit 0 is 1 when a phrase was used. Bit 1 is 1 when right turns play from the far end of the span. Bit 2 is 1 when the phrase chose the pass count. Bit 3 is 1 when channel 10 was left on its attacks. Bit 4 is 1 when sustain, expression, and pitch bend walked with the span. Other bits are 0. |
| 8 | 4 | Span, in ticks. 1 for note, tick, and split. The span length for span and all. |
| 12 | 2 | Ticks per quarter. Must match the header. |
| 14 | 2 | Format, 0 or 1. Must match the header. |
| 16 | 4 | Segment count. |
| 20 | 4 | Horizon. The exclusive end tick the fold used. |
| 24 | 4 | CRC-32 of the notes, in the order track, start, channel, pitch, duration, velocity, release. |

Restore checks the note against the score. If the CRC, the sizes, the division, or the format do not match, the file still plays and Restore is not offered from the note.

A remainder shorter than one span is not a segment. It stays at the end. The span and the horizon are enough to find it again.

Note mode lays one note of a channel on each segment. Channel 1 uses the phrase. Channel 2 uses the same passes with the fold turned over, and the channels alternate. The start, the track, and the channel stay. Pitch, velocity, and duration move. Tick mode lays every note that shares a start on one segment. Span mode lays every note whose start falls in that many ticks on one segment. Notes that start in the remainder stay put.

All runs the same passes three times: note, then tick, then span. The span is measured after the note and the tick have moved, and that length is the horizon in the note. Restore undoes the span, then the tick, then the note. Odd channels walk the mirror only for the note. Tick and span use the phrase on every channel.

Split lays pitches on the phrase and durations on the mirror. Every channel uses that pair of dragons. The start, the track, and the channel stay. Velocity moves with the pitch. The release moves with the duration.

Bit 3 is set when Leave the kit was on. Note, split, and all can set it. Those folds leave channel 10, the drum kit, on its original attacks and walk only the other channels. The horizon All stores is then the length of those other channels after the note and the tick, plus the messages that are not notes. Turn the switch off and bit 3 stays clear: channel 10 walks with the other channels. Tick and span always leave the bit clear and still move the kit in time. A file from before this bit existed has it clear. Restore of that file still undoes a kit that was scrambled.

Bit 4 is set when Walk the pedal was on. Span and all can set it. Sustain (controller 64), expression (controller 11), and pitch bend whose tick falls inside a span move with that span. A right turn mirrors them inside the span the same way it mirrors a note. The remainder stays. Volume, program changes, and every other message stay at their ticks. Note, tick, and split leave the bit clear. A file from before this bit existed has it clear, and Restore leaves those controllers where they are.

When bit 1 is set, a span's attacks are mirrored inside the span if that step of the curve turns right. Each note keeps its length. Doing it again puts the attack back. The remainder is not a segment, so it is left alone.

Bit 2 is set when Passes was Automatic and a phrase was used. Automatic and a number of the same count are different curves. The note records which one was used. It still does not record the phrase.

Tempo, meter, program changes, and every message that is not a note stay at their ticks.

Turn the note off and this event is absent. The file is ordinary MIDI.

A release in a MIDI file names a channel and a pitch, not which attack it belongs to. Reading releases in file order gives each one the earliest attack of that pitch that is still sounding. That is the right length when the earlier attack also ends first. It is the wrong length when a fold has laid a long note over a shorter note of the same pitch: the short release closes the long attack, the checksum no longer matches, and Restore refuses the file even though it still plays.

Version 2 is written only in that case. The 28 bytes above stay as they are, and these bytes follow them, little-endian:

| Offset | Size | Field |
| --- | --- | --- |
| 28 | 4 | How many pitches needed a pairing. |
|  | 2 | Track. |
|  | 1 | Channel. |
|  | 1 | Pitch. |
|  | 4 | How many notes of that pitch are on that track. |
|  | 4 each | The attack closed by each release, in the order the releases are written. Attack 0 is the first attack of that pitch written on that track. |

The attack numbers are each of 0, 1, 2, … once. A pitch whose releases already line up is left out. The phrase is not in the table. A table that is not that permutation is ignored. The file still plays, and Restore is not offered from the note.

A file written before this table existed has version 1. Overlapping pitches in that file still play, and Restore cannot trust their lengths. Export it again.
