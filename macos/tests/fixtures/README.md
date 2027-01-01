# Test fixtures

Real speech is required to prove that the TinyASR engine works, so the test suites use four short clips from
**Google FLEURS** (`dev` split, CC-BY-4.0 at <https://huggingface.co/datasets/google/fleurs>), extracted from the
public `dev.tar.gz` archives for `fa_ir` and `en_us` and stored here as 16 kHz mono WAV files.

| File | Language | Duration | Reference transcript (`raw`) |
|---|---|---:|---|
| `audio/fa-scientists.wav` | Persian | 6.6 s | به گفته دانشمندان، انفجار ناشی از این برخورد بسیار گسترده بود. |
| `audio/fa-competition.wav` | Persian | 9.5 s | بزرگترین مسابقه سال در ماه دسامبر در زمین‌های چوگان «لاس کانیتاس» اتفاق می‌افتد. |
| `audio/en-satellite.wav` | English | 6.5 s | When you call someone who is thousands of miles away, you are using a satellite. |
| `audio/en-islands.wav` | English | 4.4 s | The east African islands are in the Indian Ocean off the eastern coast of Africa. |

`manifest.json` records for each clip the FLEURS utterance id (`fleursId`), language, duration, `raw` (with
punctuation), `normalized` (lower-cased, unpunctuated), speaker gender and the SHA-256 of the WAV file, plus the
source archive URLs and the CC-BY-4.0 licence link.
