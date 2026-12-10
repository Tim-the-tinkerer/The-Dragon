# Changelog

## 1.0.6

Walk the pedal is a switch on Span and All. It starts off. Turn it on and sustain, expression, and pitch bend that sit inside a span move with that span. The fold note records the switch. `--walk-pedal` is the command-line way to turn it on.

## 1.0.5

Leave the kit is a switch on Note, Split, and All. It starts on, so channel 10 stays on its attacks. Turn it off and the kit walks with the other channels. The fold note records the switch. `--fold-kit` is the command-line way to turn it off.

## 1.0.4

Note, Split, and All leave channel 10 on its attacks. On a General MIDI file that channel is the drum kit, and scrambling it turns a snare into a cowbell. Tick and Span still move those hits in time. The fold note records the choice. A file from an earlier version still restores a kit that was scrambled.

## 1.0.3

Split sends the pitches down the phrase and the durations down the mirror. The attacks stay on each channel. Velocity walks with the pitch. The release walks with the duration.

## 1.0.2

All runs the note scramble, then the tick scramble, then the span scramble, on the same passes. Restore undoes them in the other order. The span length is the one measured after the note and the tick have moved.

## 1.0.1

Restore works after a folded file is opened again. When the same pitch overlaps on one channel, the fold note records which release belongs to which attack. A file from 1.0.0 does not have that record. Export it again, then Restore.

## 1.0.0

The first version. A MIDI file folds on the Heighway dragon.

Note gives each channel its own dragon. Tick keeps a chord together. Span moves a stretch of the score, and a right turn can play that stretch from its far end. The phrase is not stored. The original file is left alone.
