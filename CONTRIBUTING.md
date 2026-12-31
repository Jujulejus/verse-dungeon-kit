# Contributing

Thanks for helping! Small pull requests are easier to review than large ones.

## Reporting a bug

Open an issue with your UEFN version, the compiler or log message, and your room template settings.

## Sending a pull request

1. Fork the repository and create a branch.
2. Copy `DungeonKit` into a UEFN project, then build the Verse code.
3. Test in a session: generate several dungeons and open the map.
4. Open the pull request, and say what you changed and how you tested it.

## Style

- Types in `snake_case`, everything else in `PascalCase`.
- Mark as `<public>` only what other projects need.
- Comments explain why, not what.

## Ideas to start with

- Per-player exploration
- Editable map colors
- Weighted room templates (rare rooms)
- A guaranteed room, such as a boss room, far from the start
- Dungeons with several floors
- Seeded generation, to replay the same dungeon
