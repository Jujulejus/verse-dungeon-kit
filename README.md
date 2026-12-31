# Verse Dungeon Kit

Room-based procedural dungeons for UEFN, with a minimap and a full map, in two Verse devices.

- Assembles your own room props door to door, without overlaps
- Closes leftover doorways with dead ends, or a wall when nothing fits
- Retries until the dungeon has the number of rooms you asked for
- Minimap and full map with explored rooms, players, markers and a trail back to the start
- Room queries for loot, enemies and AI navigation

## Install

1. Copy the `DungeonKit` folder into the `Content` folder of your UEFN project.
2. Build Verse code.
3. Place `dungeon_generator_device` and `dungeon_map_device` in your level.

## Set up the generator

| Setting | What to put |
|---|---|
| `StartPoint` | A button placed where the start room must appear |
| `GenerateButton`, `ClearButton` | Optional buttons for testing |
| `StartRoom` | The first room |
| `RoomTemplates` | The rooms to pick from. Two or more are recommended |
| `DeadEndTemplates` | Rooms with one door |
| `EmergencyWallAsset` | A wall prop, used when no dead end fits |
| `MaxRooms` | Start room included, dead ends excluded |

For each room template:

- **`Asset`**: the room as a single prop, with its pivot at the center of the floor.
- **`BoxExtent`**: half of the room size, in centimeters. A 20 m x 10 m room is `X = 1000, Y = 500`.
- **`Doors`**: the position of each doorway relative to the pivot, and `OutwardYaw`, the direction leaving the room (`0` = +X, `90` = +Y, `180` = -X, `270` = -Y).
- **`MapBoxes`**: optional boxes that describe an L, T or U shaped room on the map.

## Set up the map

Set `Generator` to your generator device and `MapTrigger` to an Input Trigger device. The minimap needs nothing else.

## Use it from your code

```verse
using { /Fortnite.com/Devices }
using { /Verse.org/Simulation }
using { DungeonKit }

my_game_device := class(creative_device):
    @editable Dungeon : dungeon_generator_device = dungeon_generator_device{}
    @editable DungeonMap : dungeon_map_device = dungeon_map_device{}

    # Turn off GenerateOnBegin on the generator when you call Generate yourself.
    OnBegin<override>()<suspends> : void =
        Dungeon.Generate(20)
        DungeonMap.SetMarkers(Dungeon.GetRoomCenters())
```

| Generator | |
|---|---|
| `Generate(RoomCount)` | Builds a new dungeon and waits until it is ready |
| `Clear()` | Removes the dungeon |
| `DungeonReadyEvent`, `DungeonClearedEvent` | Events to await or subscribe to |
| `FindRoomAt[Position]`, `FindClosestRoom[Position]` | Index of a room in `SpawnedRooms` |
| `GetPathToStart(RoomIndex)` | Room indexes back to the start |
| `GetRoomCenters()` | Every room center except the start |

| Map | |
|---|---|
| `SetMarkers(Positions)` | Draws yellow markers. A new dungeon removes them |
| `RevealAll()` | Shows unexplored rooms |
| `CloseMap(Player)` | Closes the full map |

## Limits

- Dungeons have one floor: overlap checks ignore height.
- Collision uses the bounding box of a room, even for L, T and U shapes.
- Exploration is shared by all players.
- Spawned rooms count towards the island's prop and memory limits.

## Contributing

Bug reports, ideas and pull requests are welcome. See [CONTRIBUTING.md](CONTRIBUTING.md).

## License

[MIT](LICENSE). Not affiliated with or endorsed by Epic Games.
