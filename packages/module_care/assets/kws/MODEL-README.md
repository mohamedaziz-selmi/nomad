# "Hey Iroh" keyword model

`sherpa-onnx-kws-zipformer-zh-en-3M-2025-12-20`, the chunk-16 streaming variant (more accurate than chunk-8 on quiet and phone-quality speech, see below):
a ~3M-parameter zipformer transducer trained by the k2-fsa project (icefall) for keyword spotting,
in Chinese and English. Download: <https://github.com/k2-fsa/sherpa-onnx/releases/tag/kws-models>.
sherpa-onnx is Apache-2.0; the model archive carries no separate licence file.

| File here | File in the archive |
|---|---|
| `encoder.int8.onnx` | `encoder-epoch-13-avg-2-chunk-16-left-64.int8.onnx` |
| `decoder.onnx` | `decoder-epoch-13-avg-2-chunk-16-left-64.onnx` |
| `joiner.int8.onnx` | `joiner-epoch-13-avg-2-chunk-16-left-64.int8.onnx` |
| `tokens.txt` | `tokens.txt` |

English keywords are written in ARPAbet phones (the archive's `en.phone` lexicon, not bundled):
"Hey Iroh" is `HH EY1 AY1 R OW1`.

Why this one: the earlier English-only 2024 model (`gigaspeech-3.3M-2024-01-01`) aborts on its first
decode in sherpa-onnx 2.0.1 (`Reshape /downsample/Reshape_1` shape mismatch). This one, checked on
Windows with the same engine: its own test recordings decode correctly, and with three synthetic
voices "Hey Iroh" / "Hi Iroh" were found 9 times out of 9, while "Hey there", "Hey hero",
"Hey, the iron is hot" and "I row the boat" never triggered it (0 of 12).

Second round (real phones heard nothing): 21 synthetic "Hey / Hi Iroh" recordings × 3 speeds,
each clean, with pink noise at 10 dB SNR, at 12 % volume and band-limited like a phone (180),
against 10 look-alike phrases the same way (360), fed in 20 ms chunks like the microphone:

| Setup | Found | False |
|---|---|---|
| chunk-8, no levelling (the first build) | 110 / 180 | 0 / 360 |
| chunk-8, levelling | 121 / 180 | 0 / 360 |
| **chunk-16, levelling (now)** | **144 / 180** | **0 / 360** |
| chunk-16, levelling, keywords boosted (`:2.0 #0.15`) | 146 / 180 | 4 / 360 |

Quiet speech went from 12 / 45 to 43 / 45: the app now levels the microphone (`IrohWakeWord`)
before the model hears it. Boosting the keywords caught 2 more but woke on 4 look-alikes, so
the defaults stay.

Third round, a real voice (the owner's, American English, through the emulator's microphone,
which cuts everything above 4 kHz). An English recogniser heard his "Hey Iroh"s as "HEY IDOL",
"YEA IDOM", "HEY ADEN", "HEY IDUM": the R in "Iroh" comes out tapped, which the model hears as
a D. With only the "R" spellings, 0 of 6 were found; with the "eye-doh" spellings added
(`HH EY1 AY1 D OW1`, `… D AH0`, `… D AH0 L`, `… D AH0 M`), 1 of 6 on that band-limited audio,
still 0 of his "Hello / Hey there / I owe you" and 0 of the 360 look-alikes. Phones record the
full band; the in-app "Try Hey Iroh" test (with "Save the recording") is the way to measure there.

Fourth round, choosing a phrase this model hears well. Six candidates, synthetic voices × 3
speeds × 5 conditions (clean, noisy, quiet, phone-band, emulator-band), against 810 look-alikes
("hey you", "hello there", "my uncle said", "they lived a nomadic life"…):

| Phrase | Found (one spelling) | Best tuned | False |
|---|---|---|---|
| Hey Uncle | 8 / 45 | – | 0 |
| Okay Uncle | 23 / 45 | 22 / 45 | 0 |
| Hello Uncle | 19 / 45 | – | 0 |
| Hey Nomad | 12 / 45 | – | 0 |
| Okay Nomad | 21 / 45 | 21 / 45 | 0 |
| **Hello Nomad** | 20 / 45 | **29 / 45** (5 spellings, `:3.0 #0.08`; 8 / 9 emulator-band) | **0** |

"Hello Nomad" is now the main phrase; "Hey Iroh" is still accepted (118 / 180 alongside it, as the
two compete in the search). Neither woke on the owner's own "Hello / Hey there / I owe you".
