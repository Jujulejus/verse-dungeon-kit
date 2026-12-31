# Verse Dungeon Kit - room-based procedural dungeon generator for UEFN.
# SPDX-License-Identifier: MIT

using { /Fortnite.com/Devices }
using { /Verse.org/Simulation }
using { /Verse.org/Random }
using { /UnrealEngine.com/Temporary/SpatialMath }

# A doorway of a room, relative to the pivot of the room prop.
dungeon_door<public> := class:
    @editable LocalPosition<public> : vector3 = vector3{}
    # Direction pointing out of the room, in degrees (0 = +X, 90 = +Y).
    @editable OutwardYaw<public> : float = 0.0

# One box of a room footprint. Use several for L, T or U shaped rooms.
dungeon_box<public> := class:
    @editable LocalCenter<public> : vector3 = vector3{}
    @editable HalfExtent<public> : vector3 = vector3{}

dungeon_room_template<public> := class:
    @editable Asset<public> : creative_prop_asset = DefaultCreativePropAsset
    # Half size of the whole room, centered on the prop pivot. Used for collision.
    @editable BoxExtent<public> : vector3 = vector3{}
    @editable Doors<public> : []dungeon_door = array{}
    # Optional. When empty, the map draws BoxExtent.
    @editable MapBoxes<public> : []dungeon_box = array{}

# Axis-aligned box in world space (Extent is the half size).
dungeon_world_box<public> := struct:
    Center : vector3
    Extent : vector3

dungeon_room<public> := struct:
    Center : vector3
    # Zero for an emergency wall, which is not a real room.
    Extent : vector3
    Prop : ?creative_prop
    # Index of the room this one was attached to, -1 for the start room.
    ParentRoom : int
    Shape : []dungeon_world_box
    EntrancePosition : vector3
    # Unit vector pointing from the parent room into this room.
    EntranceDirection : vector3

dungeon_doorway<public> := struct:
    Position : vector3
    Room : int
    OutDirection : vector3

dungeon_open_door := struct:
    WorldPos : vector3
    WorldYaw : float
    TemplateIndex : int
    OwnerRoom : int

dungeon_generator_device<public> := class(creative_device):

    # The start room is spawned at this button's position.
    @editable StartPoint : button_device = button_device{}
    @editable GenerateButton : button_device = button_device{}
    @editable ClearButton : button_device = button_device{}
    @editable GenerateOnBegin : logic = true

    @editable StartRoom : dungeon_room_template = dungeon_room_template{}
    @editable RoomTemplates : []dungeon_room_template = array{}
    # Rooms with a single door, used to close the remaining doorways.
    @editable DeadEndTemplates : []dungeon_room_template = array{}
    # Closes a doorway when no dead end fits.
    @editable EmergencyWallAsset : creative_prop_asset = DefaultCreativePropAsset

    # Start room included, dead ends excluded.
    @editable MaxRooms : int = 15
    @editable MaxGenerationAttempts : int = 20
    @editable MaxPlacementAttempts : int = 100
    # How much two rooms may overlap, in centimeters.
    @editable OverlapTolerance : float = 50.0
    # Pause between two rooms, so spawning is spread over several frames.
    @editable SpawnInterval : float = 0.1

    # Signaled when a dungeon is complete and closed.
    DungeonReadyEvent<public> : event() = event(){}
    # Signaled when the current dungeon is removed, including just before a new one is built.
    DungeonClearedEvent<public> : event() = event(){}

    var<private> SpawnedRooms<public> : []dungeon_room = array{}
    var<private> Doorways<public> : []dungeon_doorway = array{}
    var<private> IsGenerating<public> : logic = false
    var<private> OpenDoors<private> : []dungeon_open_door = array{}
    var<private> MainRoomCount<private> : int = 0

    OnBegin<override>()<suspends> : void =
        GenerateButton.InteractedWithEvent.Subscribe(OnGeneratePressed)
        ClearButton.InteractedWithEvent.Subscribe(OnClearPressed)
        if (GenerateOnBegin?):
            Generate(MaxRooms)

    OnGeneratePressed<private>(Agent : agent) : void =
        spawn{ Generate(MaxRooms) }

    OnClearPressed<private>(Agent : agent) : void =
        Clear()

    # --- Public API ---

    # Replaces the current dungeon. Returns false when a generation is already running.
    Generate<public>(RoomCount : int)<suspends> : logic =
        if (IsGenerating?):
            return false
        set IsGenerating = true
        DungeonClearedEvent.Signal()
        var Attempt : int = 0
        loop:
            set Attempt += 1
            RemoveAllRooms()
            Sleep(SpawnInterval)
            # The last attempt is kept even if it has fewer rooms than requested.
            IsLastAttempt := logic{Attempt >= MaxGenerationAttempts}
            Done := BuildDungeon(RoomCount, IsLastAttempt)
            if (Done?):
                break
        set IsGenerating = false
        Print("Dungeon ready: {SpawnedRooms.Length} rooms, attempt {Attempt}.")
        DungeonReadyEvent.Signal()
        return true

    # Ignored while a generation is running.
    Clear<public>() : void =
        if (not IsGenerating?):
            RemoveAllRooms()
            DungeonClearedEvent.Signal()

    # Index of the room containing a position (height is ignored).
    FindRoomAt<public>(Pos : vector3)<transacts><decides> : int =
        var Found : ?int = false
        for (Index -> Room : SpawnedRooms, Box : Room.Shape, IsInside[Pos, Box.Center, Box.Extent]):
            set Found = option{Index}
        if (not Found?):
            for (Index -> Room : SpawnedRooms, Room.Extent.X > 0.0, IsInside[Pos, Room.Center, Room.Extent]):
                set Found = option{Index}
        Found?

    # Same as FindRoomAt, but falls back to the closest room. Useful for AI standing in a doorway.
    FindClosestRoom<public>(Pos : vector3)<transacts><decides> : int =
        var Best : ?int = false
        if (Exact := FindRoomAt[Pos]):
            set Best = option{Exact}
        else:
            var BestScore : float = Inf
            for (Index -> Room : SpawnedRooms, Room.Extent.X > 0.0):
                GapX := LargerOf(0.0, AbsFloat(Pos.X - Room.Center.X) - Room.Extent.X)
                GapY := LargerOf(0.0, AbsFloat(Pos.Y - Room.Center.Y) - Room.Extent.Y)
                Score := GapX * GapX + GapY * GapY
                if (Score < BestScore):
                    set BestScore = Score
                    set Best = option{Index}
        Best?

    # Room indexes from FromRoom back to the start room, both included.
    GetPathToStart<public>(FromRoom : int)<transacts> : []int =
        var Path : []int = array{}
        var Current : int = FromRoom
        loop:
            if (Room := SpawnedRooms[Current]):
                set Path += array{Current}
                set Current = Room.ParentRoom
            else:
                break
        return Path

    # Centers of every room except the start room. Useful to place loot or enemies.
    GetRoomCenters<public>()<transacts> : []vector3 =
        for (Index -> Room : SpawnedRooms, Index > 0, Room.Extent.X > 0.0):
            Room.Center

    GetStartPosition<public>()<transacts> : vector3 =
        StartPoint.GetTransform().Translation

    # --- Generation ---

    RemoveAllRooms<private>() : void =
        for (Room : SpawnedRooms):
            if (OldProp := Room.Prop?):
                OldProp.Dispose()
        set SpawnedRooms = array{}
        set Doorways = array{}
        set OpenDoors = array{}
        set MainRoomCount = 0

    BuildDungeon<private>(RoomCount : int, AllowIncomplete : logic)<suspends> : logic =
        StartPos := GetStartPosition()
        SpawnResult := SpawnProp(StartRoom.Asset, StartPos, YawRotation(0.0))
        StartExtent := RotatedExtent(StartRoom.BoxExtent, 0.0)
        set SpawnedRooms = array{dungeon_room{
            Center := StartPos,
            Extent := StartExtent,
            Prop := SpawnResult(0),
            ParentRoom := -1,
            Shape := MakeShape(StartRoom, StartPos, 0.0, StartExtent),
            EntrancePosition := StartPos,
            EntranceDirection := YawToDirection(0.0)
        }}
        set MainRoomCount = 1
        RegisterDoors(StartRoom, StartPos, 0.0, -1, -1, 0)

        # Breadth first: the oldest open door is always extended next.
        loop:
            if (MainRoomCount < RoomCount, NextDoor := OpenDoors[0], Rest := OpenDoors.RemoveElement[0]):
                set OpenDoors = Rest
                PlacedRoom := TryPlaceRoom(NextDoor)
                if (not PlacedRoom?):
                    CloseDoor(NextDoor)
                Sleep(SpawnInterval)
            else:
                break

        if (MainRoomCount < RoomCount, not AllowIncomplete?):
            return false
        for (Door : OpenDoors):
            CloseDoor(Door)
        set OpenDoors = array{}
        return true

    TryPlaceRoom<private>(Target : dungeon_open_door) : logic =
        var Placed : logic = false
        var Tries : int = 0
        loop:
            if (Placed? or Tries >= MaxPlacementAttempts or RoomTemplates.Length = 0):
                break
            set Tries += 1
            TemplateIndex := GetRandomInt(0, RoomTemplates.Length - 1)
            # The same room never follows itself when there is a choice.
            IsRepeat := logic{RoomTemplates.Length > 1 and TemplateIndex = Target.TemplateIndex}
            if (not IsRepeat?, Template := RoomTemplates[TemplateIndex], Template.Doors.Length > 0):
                DoorIndex := GetRandomInt(0, Template.Doors.Length - 1)
                set Placed = TryAttach(Template, DoorIndex, Target)
                if (Placed?, NewRoom := SpawnedRooms[SpawnedRooms.Length - 1], Entrance := Template.Doors[DoorIndex]):
                    set MainRoomCount += 1
                    RoomYaw := Target.WorldYaw + 180.0 - Entrance.OutwardYaw
                    RegisterDoors(Template, NewRoom.Center, RoomYaw, DoorIndex, TemplateIndex, SpawnedRooms.Length - 1)
        return Placed

    CloseDoor<private>(Target : dungeon_open_door) : void =
        var Closed : logic = false
        # Every dead end is tried once, starting from a random one.
        Total := DeadEndTemplates.Length
        if (Total > 0):
            Offset := GetRandomInt(0, Total - 1)
            for (Try := 0..Total - 1):
                if (not Closed?, Pick := Mod[Offset + Try, Total], Template := DeadEndTemplates[Pick]):
                    set Closed = TryAttach(Template, 0, Target)
        if (not Closed?):
            SpawnResult := SpawnProp(EmergencyWallAsset, Target.WorldPos, YawRotation(Target.WorldYaw + 180.0))
            set SpawnedRooms += array{dungeon_room{
                Center := Target.WorldPos,
                Extent := vector3{},
                Prop := SpawnResult(0),
                ParentRoom := Target.OwnerRoom,
                Shape := array{},
                EntrancePosition := Target.WorldPos,
                EntranceDirection := YawToDirection(Target.WorldYaw)
            }}

    # Spawns Template so that its door DoorIndex faces Target, unless it would overlap a room.
    TryAttach<private>(Template : dungeon_room_template, DoorIndex : int, Target : dungeon_open_door) : logic =
        if (Entrance := Template.Doors[DoorIndex]):
            RoomYaw := Target.WorldYaw + 180.0 - Entrance.OutwardYaw
            RoomRot := YawRotation(RoomYaw)
            RoomPos := Target.WorldPos - RoomRot.RotateVector(Entrance.LocalPosition)
            WorldExtent := RotatedExtent(Template.BoxExtent, RoomYaw)
            if (not OverlapsRoom[RoomPos, WorldExtent]):
                SpawnResult := SpawnProp(Template.Asset, RoomPos, RoomRot)
                set SpawnedRooms += array{dungeon_room{
                    Center := RoomPos,
                    Extent := WorldExtent,
                    Prop := SpawnResult(0),
                    ParentRoom := Target.OwnerRoom,
                    Shape := MakeShape(Template, RoomPos, RoomYaw, WorldExtent),
                    EntrancePosition := Target.WorldPos,
                    EntranceDirection := YawToDirection(Target.WorldYaw)
                }}
                return true
        return false

    RegisterDoors<private>(Template : dungeon_room_template, RoomPos : vector3, RoomYaw : float, EntranceIndex : int, TemplateIndex : int, OwnerRoom : int) : void =
        RoomRot := YawRotation(RoomYaw)
        for (Index -> Door : Template.Doors, Index <> EntranceIndex):
            DoorPos := RoomPos + RoomRot.RotateVector(Door.LocalPosition)
            DoorYaw := RoomYaw + Door.OutwardYaw
            set OpenDoors += array{dungeon_open_door{WorldPos := DoorPos, WorldYaw := DoorYaw, TemplateIndex := TemplateIndex, OwnerRoom := OwnerRoom}}
            set Doorways += array{dungeon_doorway{Position := DoorPos, Room := OwnerRoom, OutDirection := YawToDirection(DoorYaw)}}

    MakeShape<private>(Template : dungeon_room_template, RoomPos : vector3, RoomYaw : float, WorldExtent : vector3) : []dungeon_world_box =
        if (Template.MapBoxes.Length = 0):
            return array{dungeon_world_box{Center := RoomPos, Extent := WorldExtent}}
        RoomRot := YawRotation(RoomYaw)
        Boxes := for (Box : Template.MapBoxes):
            dungeon_world_box:
                Center := RoomPos + RoomRot.RotateVector(Box.LocalCenter)
                Extent := RotatedExtent(Box.HalfExtent, RoomYaw)
        return Boxes

    # --- Geometry ---

    OverlapsRoom<private>(Pos : vector3, Extent : vector3)<transacts><decides> : void =
        var Hit : logic = false
        for:
            Room : SpawnedRooms
            AbsFloat(Room.Center.X - Pos.X) < Room.Extent.X + Extent.X - OverlapTolerance
            AbsFloat(Room.Center.Y - Pos.Y) < Room.Extent.Y + Extent.Y - OverlapTolerance
        do:
            set Hit = true
        Hit?

    IsInside<private>(Pos : vector3, Center : vector3, Extent : vector3)<transacts><decides> : void =
        AbsFloat(Pos.X - Center.X) <= Extent.X
        AbsFloat(Pos.Y - Center.Y) <= Extent.Y

    # Half size of the axis-aligned box that contains the rotated one.
    RotatedExtent<private>(Extent : vector3, Yaw : float)<transacts> : vector3 =
        CosYaw := AbsFloat(Cos(DegreesToRadians(Yaw)))
        SinYaw := AbsFloat(Sin(DegreesToRadians(Yaw)))
        vector3{X := Extent.X * CosYaw + Extent.Y * SinYaw, Y := Extent.X * SinYaw + Extent.Y * CosYaw, Z := Extent.Z}

    YawRotation<private>(Yaw : float)<transacts> : rotation =
        MakeRotation(vector3{X := 0.0, Y := 0.0, Z := 1.0}, DegreesToRadians(Yaw))

    YawToDirection<private>(Yaw : float)<transacts> : vector3 =
        vector3{X := Cos(DegreesToRadians(Yaw)), Y := Sin(DegreesToRadians(Yaw)), Z := 0.0}

    AbsFloat<private>(Value : float)<computes> : float =
        if (Value < 0.0) then -Value else Value

    LargerOf<private>(A : float, B : float)<computes> : float =
        if (A > B) then A else B
