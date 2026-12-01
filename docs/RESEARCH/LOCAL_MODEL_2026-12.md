# On-device assistant with Apple Foundation Models (2026-12-01)

Question: can the assistant run on the Mac, with no account and nothing sent anywhere, as Editroom's "Local" does?

## Who can use it

`SystemLanguageModel.default.availability` must be `.available`. It is not on:

- Intel Macs (our build is universal): `.deviceNotEligible`
- macOS before 26: the framework is missing (we deploy to 13, so the code sits behind `#if canImport(FoundationModels)`
  and `if #available(macOS 26, *)`)
- Apple Intelligence turned off, a region or language where it is not offered: `.appleIntelligenceNotEnabled`
- the model still downloading: `.modelNotReady`

So it is an extra for some users, never the only path. The app shows it only when available, and says why when not.

## What it can do (probe on an M1 Max, macOS 27.2)

A probe gave the model four tools (`get_captions`, `delete_range`, `add_music`, and a `remove_silences` that finds the
silences itself) and a transcript with two silences.

| Prompt | With only `delete_range` | With `remove_silences` too |
|---|---|---|
| "Cut the silences and add calm music" | Read the captions, then deleted 0-4.1 s (speech), 4.1-9.8 s (right) and 15-15 s (nothing); missed 15-21.5 s. 14 s | `remove_silences`, `add_music calm`. 3.6 s |
| "Quita los silencios y pon música tranquila" | | Same two calls, answered in Spanish. 3.4 s |
| "Delete from 15 to 21.5 seconds" | | `delete_range 15.0 21.5`. 2.6 s |

It picks the right tool and fills simple arguments well. Reasoning over timestamps fails: it is a small model with a
small context, and it would also not fit our 42 tool descriptions.

## Recommendation

A Local backend with its own short list of high-level tools, each one deterministic inside: remove silences, add music
(style), subtitles on/off, loudness, voice isolation, trim start/end, delete a range the user names, export. Rules:

- Never let it compute times from a transcript; tools that need times take what the user said, or find them in code.
- One request, a few tool calls, one undo step.
- Same `AgentBackend` interface as Claude Code, so the chat UI stays one.

Cost: one backend and about ten tool wrappers over existing editor calls. Not a 0.8 blocker; the follow-up is in
`docs/TASK_TODO.md`.
