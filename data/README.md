# Data directory

Three runtime datasets are bundled with the repository so the server is self-contained
without a build machine (see `.gitignore`); all other generated/scraped datasets are excluded
and can be rebuilt with the scripts in `tools/`:

| File | Committed | Regenerate / update with | Notes |
|---|---|---|---|
| `youtube_corpus.json` | Yes | `python3 tools/sync_parroto_corpus.py` | Full playable corpus (764 courses / 19,993 sentences), word-level captions and whole-sentence clipping |
| `bili_audio_map.json` | Yes | `python3 tools/apply_bili_seed.py` | High-confidence YouTube ID → Bilibili `(bvid, cid)` audio map, auto-extended by `server/bili_seed.py` |
| `bili_catalog_seed.json` | Yes | `python3 tools/build_bili_seed.py` / `tools/expand_bili_seed.py` | Static Bilibili collection part index `(bvid, cid, duration, part)`; the server reads only this file plus the reachable `playurl` API |
| `parroto_catalog.json` | No | `python3 tools/sync_parroto_catalog.py` | Public course catalog (25 topics / 1,712 lessons), requires Node + Chrome for short-lived public token capture |
| `parroto_video_ids.json` | No | `node tools/parroto_resolve_ids.mjs` | YouTube IDs resolved from lesson pages |
| `corpus_ids.json` | No | `python3 tools/sync_parroto_corpus.py` | Course ID order consumed by `tools/fetch_youtube_corpus.py` |
| `anki_deck.json` | No | `python3 tools/build_anki_deck.py` | Vocabulary deck built from local dictionaries in `data/dict_src/` |

`dict_src/` holds third-party dictionary exports and is also excluded. Only the bundled runtime
datasets, code and documentation are published here.

The server loads the bundled corpus instantly, auto-fills high-confidence audio mappings from
the static seed on startup and every 6 hours, and checks Bilibili `playurl` availability — all
on the server itself, with no external workstation required.
