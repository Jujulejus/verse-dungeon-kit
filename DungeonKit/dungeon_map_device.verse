# Verse Dungeon Kit - minimap and full map for dungeon_generator_device.
# SPDX-License-Identifier: MIT

using { /Fortnite.com/Characters }
using { /Fortnite.com/Devices }
using { /Verse.org/Colors }
using { /Verse.org/Simulation }
using { /UnrealEngine.com/Temporary/SpatialMath }
using { /UnrealEngine.com/Temporary/UI }

dungeon_map_layer := type{_X:int where 0 <= _X, _X <= 2147483647}

dungeon_map_rect := struct:
    X : float
    Y : float
    W : float
    H : float

# What the minimap showed last, to skip a redraw when nothing moved.
dungeon_map_snapshot := class:
    Pos : vector3
    Fwd : vector3
    Time : float

dungeon_map_device<public> := class(creative_device):

    @editable Generator : dungeon_generator_device = dungeon_generator_device{}
    # Opens and closes the full map.
    @editable MapTrigger : input_trigger_device = input_trigger_device{}

    @editable MapSize : float = 600.0
    # Pixels per centimeter.
    @editable MapScale : float = 0.06
    @editable MapRefreshRate : float = 0.1
    # When false, the map stays centered on the start room.
    @editable FollowPlayer : logic = true

    @editable ShowMiniMap : logic = true
    @editable MiniMapSize : float = 230.0
    # 1.0 shows the same area as the full map.
    @editable MiniMapZoom : float = 1.0
    @editable MiniMapRefreshRate : float = 0.1
    # Position of the top right corner, from 0.0 to 1.0.
    @editable MiniMapAnchorX : float = 0.985
    @editable MiniMapAnchorY : float = 0.10

    # Dotted trail back to the start room, shown periodically.
    @editable ShowPathToStart : logic = true
    @editable PathSpacing : float = 250.0
    @editable PathPeriod : float = 5.0
    @editable PathVisibleSeconds : float = 2.5
    @editable PathMaxDots : int = 16

    var<private> FullMaps<private> : [player]?canvas = map{}
    var<private> FullMapSessions<private> : [player]int = map{}
    var<private> MiniMaps<private> : [player]?canvas = map{}
    var<private> Snapshots<private> : [player]dungeon_map_snapshot = map{}
    var<private> ExploredRooms<private> : [int]logic = map{}
    var<private> Markers<private> : []vector3 = array{}

    OnBegin<override>()<suspends> : void =
        MapTrigger.PressedEvent.Subscribe(OnMapPressed)
        Generator.DungeonReadyEvent.Subscribe(ResetExploration)
        Generator.DungeonClearedEvent.Subscribe(ResetExploration)
        spawn{ ExplorationLoop() }
        if (ShowMiniMap?):
            spawn{ MiniMapLoop() }

    # --- Public API ---

    # World positions drawn as yellow squares (loot, objectives...). Replaces the previous list.
    SetMarkers<public>(Positions : []vector3) : void =
        set Markers = Positions

    # Shows every room, explored or not.
    RevealAll<public>() : void =
        for (Index -> Room : Generator.SpawnedRooms):
            if (set ExploredRooms[Index] = true) {}

    CloseMap<public>(Viewer : player) : void =
        if (OldMap := FullMaps[Viewer]?, PlayerUI := GetPlayerUI[Viewer]):
            PlayerUI.RemoveWidget(OldMap)
        if (set FullMaps[Viewer] = false) {}
        StartSession(Viewer)

    # --- Exploration ---

    ResetExploration<private>() : void =
        set ExploredRooms = map{}
        set Markers = array{}

    # The engine has no "entered this area" event for spawned rooms, so positions are sampled.
    ExplorationLoop<private>()<suspends> : void =
        loop:
            Sleep(0.5)
            for (Player : GetPlayspace().GetPlayers(), Character := Player.GetFortCharacter[]):
                Pos := Character.GetTransform().Translation
                if (RoomIndex := Generator.FindRoomAt[Pos], not ExploredRooms[RoomIndex]?):
                    if (set ExploredRooms[RoomIndex] = true) {}

    # --- Full map ---

    OnMapPressed<private>(Agent : agent) : void =
        if (Viewer := player[Agent]):
            if (FullMaps[Viewer]?):
                CloseMap(Viewer)
            else if (PlayerUI := GetPlayerUI[Viewer]):
                NewMap := canvas{Slots := BuildMapSlots(Viewer, MapSize, MapScale)}
                PlayerUI.AddWidget(NewMap, player_ui_slot{ZOrder := 10})
                if (set FullMaps[Viewer] = option{NewMap}) {}
                Session := StartSession(Viewer)
                spawn{ FullMapLoop(Viewer, Session) }

    # A new number ends the refresh loop started with the previous one.
    StartSession<private>(Viewer : player) : int =
        Next := (FullMapSessions[Viewer] or 0) + 1
        if (set FullMapSessions[Viewer] = Next) {}
        return Next

    FullMapLoop<private>(Viewer : player, Session : int)<suspends> : void =
        loop:
            Sleep(MapRefreshRate)
            if (FullMapSessions[Viewer] = Session, OldMap := FullMaps[Viewer]?, PlayerUI := GetPlayerUI[Viewer]):
                NewMap := canvas{Slots := BuildMapSlots(Viewer, MapSize, MapScale)}
                PlayerUI.AddWidget(NewMap, player_ui_slot{ZOrder := 10})
                PlayerUI.RemoveWidget(OldMap)
                if (set FullMaps[Viewer] = option{NewMap}) {}
            else:
                break

    # --- Minimap ---

    # Players are updated one after the other to spread the cost.
    MiniMapLoop<private>()<suspends> : void =
        loop:
            Players := GetPlayspace().GetPlayers()
            if (Players.Length = 0):
                Sleep(MiniMapRefreshRate)
            else:
                Gap := MiniMapRefreshRate / (1.0 * Players.Length)
                for (Player : Players):
                    UpdateMiniMap(Player)
                    Sleep(Gap)

    UpdateMiniMap<private>(Viewer : player) : void =
        OldMap := MiniMaps[Viewer] or false
        IsVisible := logic{Generator.SpawnedRooms.Length > 0 and not FullMaps[Viewer]?}
        IsCurrent := logic{OldMap? and IsUpToDate[Viewer]}
        if (IsVisible?, IsCurrent?):
            return
        if (PlayerUI := GetPlayerUI[Viewer]):
            var NewMap : ?canvas = false
            if (IsVisible?):
                Mini := BuildMiniMap(Viewer)
                PlayerUI.AddWidget(Mini, player_ui_slot{ZOrder := 5})
                set NewMap = option{Mini}
                if (Character := Viewer.GetFortCharacter[]):
                    Snapshot := dungeon_map_snapshot:
                        Pos := Character.GetTransform().Translation
                        Fwd := Character.GetViewRotation().GetLocalForward()
                        Time := GetSimulationElapsedTime()
                    if (set Snapshots[Viewer] = Snapshot) {}
            if (Previous := OldMap?):
                PlayerUI.RemoveWidget(Previous)
            if (set MiniMaps[Viewer] = NewMap) {}

    # With several players the map always redraws, since the others may have moved.
    IsUpToDate<private>(Viewer : player)<transacts><decides> : void =
        GetPlayspace().GetPlayers().Length = 1
        Snapshot := Snapshots[Viewer]
        Character := Viewer.GetFortCharacter[]
        Distance(Character.GetTransform().Translation, Snapshot.Pos) < 12.0
        Distance(Character.GetViewRotation().GetLocalForward(), Snapshot.Fwd) < 0.02
        GetSimulationElapsedTime() - Snapshot.Time < 0.6

    BuildMiniMap<private>(Viewer : player) : canvas =
        FrameSize := MiniMapSize + 12.0
        Corner := vector2{X := MiniMapAnchorX, Y := MiniMapAnchorY}
        MiniScale := MapScale * (MiniMapSize / MapSize) * MiniMapZoom
        canvas:
            Slots := array:
                canvas_slot:
                    Anchors := anchors{Minimum := Corner, Maximum := Corner}
                    Offsets := margin{Left := 0.0, Top := 0.0, Right := FrameSize, Bottom := FrameSize}
                    Alignment := vector2{X := 1.0, Y := 0.0}
                    Widget := canvas{Slots := BuildMapSlots(Viewer, MiniMapSize, MiniScale)}

    # --- Drawing ---
    # Layers: 0 border, 1 background, 2 grid, 3 corners, 4 walls, 5 floors, 6 doors,
    # 7 path, 8-9 markers, 10-11 other players, 12-14 viewer.

    BuildMapSlots<private>(Viewer : player, Size : float, Scale : float) : []canvas_slot =
        var Slots : []canvas_slot = array{}
        if (Character := Viewer.GetFortCharacter[], FirstRoom := Generator.SpawnedRooms[0]):
            PlayerPos := Character.GetTransform().Translation
            Center := if (FollowPlayer?) then PlayerPos else FirstRoom.Center
            CurrentRoom := option{Generator.FindRoomAt[PlayerPos]}
            Unit := Size / 440.0
            Border := 2.0 * Unit

            WallColor := color{R := 0.2, G := 1.0, B := 0.35}
            FloorColor := color{R := 0.0, G := 0.08, B := 0.02}
            CurrentFloorColor := color{R := 0.0, G := 0.18, B := 0.05}
            DoorColor := color{R := 0.0, G := 0.13, B := 0.035}
            MarkerColor := color{R := 1.0, G := 0.85, B := 0.0}
            SelfColor := color{R := 1.0, G := 0.2, B := 0.2}
            OtherColor := color{R := 0.2, G := 0.6, B := 1.0}
            White := color{R := 1.0, G := 1.0, B := 1.0}
            Black := color{R := 0.0, G := 0.0, B := 0.0}

            set Slots += BuildFrame(Size, Unit, WallColor)

            for (Index -> Room : Generator.SpawnedRooms, ExploredRooms[Index]?):
                Floor2D := if (CurrentRoom? = Index) then CurrentFloorColor else FloorColor
                for (Box : Room.Shape):
                    Rel := ToMap(Box.Center, Center, Scale)
                    if (R := ClipToFrame[Rel, Box.Extent.Y * Scale + Border, Box.Extent.X * Scale + Border, Size]):
                        set Slots += array{MakeBlock(R.X, R.Y, R.W, R.H, WallColor, 4)}
                    HalfW := LargerOf(2.0, Box.Extent.Y * Scale - Border)
                    HalfH := LargerOf(2.0, Box.Extent.X * Scale - Border)
                    if (R := ClipToFrame[Rel, HalfW, HalfH, Size]):
                        set Slots += array{MakeBlock(R.X, R.Y, R.W, R.H, Floor2D, 5)}

            for (Door : Generator.Doorways, ExploredRooms[Door.Room]?):
                Rel := ToMap(Door.Position, Center, Scale)
                if (InFrame[Rel, Size]):
                    set Slots += array{MakeBlock(Rel.X, Rel.Y, 10.0 * Unit, 10.0 * Unit, DoorColor, 6)}

            if (ShowPathToStart?, RoomIndex := CurrentRoom?):
                set Slots += BuildPath(RoomIndex, PlayerPos, Center, Size, Scale)

            for (Marker : Markers):
                Rel := ToMap(Marker, Center, Scale)
                if (InFrame[Rel, Size]):
                    set Slots += array{MakeBlock(Rel.X, Rel.Y, 11.0 * Unit, 11.0 * Unit, Black, 8)}
                    set Slots += array{MakeBlock(Rel.X, Rel.Y, 8.0 * Unit, 8.0 * Unit, MarkerColor, 9)}

            for (Other : GetPlayspace().GetPlayers(), Other <> Viewer, OtherCharacter := Other.GetFortCharacter[]):
                Rel := ToMap(OtherCharacter.GetTransform().Translation, Center, Scale)
                if (InFrame[Rel, Size]):
                    set Slots += array{MakeBlock(Rel.X, Rel.Y, 16.0 * Unit, 16.0 * Unit, White, 10)}
                    set Slots += array{MakeBlock(Rel.X, Rel.Y, 11.0 * Unit, 11.0 * Unit, OtherColor, 11)}

            Me := ToMap(PlayerPos, Center, Scale)
            if (InFrame[Me, Size]):
                set Slots += array{MakeBlock(Me.X, Me.Y, 16.0 * Unit, 16.0 * Unit, White, 12)}
                set Slots += array{MakeBlock(Me.X, Me.Y, 11.0 * Unit, 11.0 * Unit, SelfColor, 13)}
                Fwd := Character.GetViewRotation().GetLocalForward()
                if (Dir := vector3{X := Fwd.Y, Y := -Fwd.X, Z := 0.0}.MakeUnitVector[]):
                    set Slots += array{MakeBlock(Me.X + Dir.X * 16.0 * Unit, Me.Y + Dir.Y * 16.0 * Unit, 6.0 * Unit, 6.0 * Unit, White, 14)}
                    set Slots += array{MakeBlock(Me.X + Dir.X * 25.0 * Unit, Me.Y + Dir.Y * 25.0 * Unit, 4.0 * Unit, 4.0 * Unit, White, 14)}
        return Slots

    BuildFrame<private>(Size : float, Unit : float, CornerColor : color)<transacts> : []canvas_slot =
        BorderColor := color{R := 0.1, G := 0.6, B := 0.25}
        BackColor := color{R := 0.0, G := 0.01, B := 0.0}
        GridColor := color{R := 0.0, G := 0.04, B := 0.01}
        Half := Size / 2.0
        var Slots : []canvas_slot = array{}
        set Slots += array{MakeBlock(0.0, 0.0, Size + 8.0 * Unit, Size + 8.0 * Unit, BorderColor, 0)}
        set Slots += array{MakeBlock(0.0, 0.0, Size, Size, BackColor, 1)}
        for (Line := 1..10):
            Pos := -Half + 40.0 * Unit * Line
            set Slots += array{MakeBlock(Pos, 0.0, 1.0, Size, GridColor, 2)}
            set Slots += array{MakeBlock(0.0, Pos, Size, 1.0, GridColor, 2)}
        CornerLen := 36.0 * Unit
        CornerThick := 4.0 * Unit
        Edge := Half + 4.0 * Unit
        for (SignX : array{-1.0, 1.0}, SignY : array{-1.0, 1.0}):
            set Slots += array{MakeBlock(SignX * (Edge - CornerLen / 2.0), SignY * Edge, CornerLen, CornerThick, CornerColor, 3)}
            set Slots += array{MakeBlock(SignX * Edge, SignY * (Edge - CornerLen / 2.0), CornerThick, CornerLen, CornerColor, 3)}
        return Slots

    # Dots appear one by one from the player towards the start room, then disappear.
    BuildPath<private>(FromRoom : int, PlayerPos : vector3, Center : vector3, Size : float, Scale : float)<transacts> : []canvas_slot =
        var Slots : []canvas_slot = array{}
        Unit := Size / 440.0
        Now := GetSimulationElapsedTime()
        var ShownDots : int = 0
        if:
            PathPeriod > 0.0
            PathVisibleSeconds > 0.0
            PathSpacing > 0.0
            Cycle := Floor[Now / PathPeriod]
            Phase := Now - PathPeriod * Cycle
            Phase < PathVisibleSeconds
            Count := Ceil[Phase / PathVisibleSeconds * PathMaxDots]
        then:
            set ShownDots = Count
        var Prev : vector3 = PlayerPos
        var Dot : int = 0
        for (RoomIndex : Generator.GetPathToStart(FromRoom), Room := Generator.SpawnedRooms[RoomIndex]):
            Gap := Distance(Prev, Room.Center)
            if (Gap > 1.0):
                var Travel : float = 0.0
                loop:
                    if (Travel >= Gap or Dot >= ShownDots):
                        break
                    Rel := ToMap(Prev + (Room.Center - Prev) * (Travel / Gap), Center, Scale)
                    if (InFrame[Rel, Size]):
                        Fade := 1.0 - (1.0 * Dot) / (1.0 * PathMaxDots)
                        DotColor := color{R := 0.1 + 0.9 * Fade, G := 0.35 + 0.65 * Fade, B := 0.15 + 0.85 * Fade}
                        DotSize := (3.0 + 4.0 * Fade) * Unit
                        set Slots += array{MakeBlock(Rel.X, Rel.Y, DotSize, DotSize, DotColor, 7)}
                    set Dot += 1
                    set Travel += PathSpacing
            set Prev = Room.Center
        return Slots

    MakeBlock<private>(X : float, Y : float, SizeX : float, SizeY : float, BlockColor : color, Layer : dungeon_map_layer)<transacts> : canvas_slot =
        Middle := vector2{X := 0.5, Y := 0.5}
        canvas_slot:
            Anchors := anchors{Minimum := Middle, Maximum := Middle}
            Offsets := margin{Left := X, Top := Y, Right := SizeX, Bottom := SizeY}
            Alignment := Middle
            ZOrder := Layer
            Widget := color_block{DefaultColor := BlockColor, DefaultDesiredSize := vector2{X := SizeX, Y := SizeY}}

    # World +X is up on the map, world +Y is right.
    ToMap<private>(World : vector3, Center : vector3, Scale : float)<computes> : vector2 =
        vector2{X := (World.Y - Center.Y) * Scale, Y := -(World.X - Center.X) * Scale}

    InFrame<private>(Point : vector2, Size : float)<transacts><decides> : void =
        AbsFloat(Point.X) < Size / 2.0
        AbsFloat(Point.Y) < Size / 2.0

    ClipToFrame<private>(Point : vector2, HalfW : float, HalfH : float, Size : float)<transacts><decides> : dungeon_map_rect =
        Half := Size / 2.0
        MinX := LargerOf(Point.X - HalfW, -Half)
        MaxX := SmallerOf(Point.X + HalfW, Half)
        MinY := LargerOf(Point.Y - HalfH, -Half)
        MaxY := SmallerOf(Point.Y + HalfH, Half)
        MaxX > MinX
        MaxY > MinY
        dungeon_map_rect{X := (MinX + MaxX) / 2.0, Y := (MinY + MaxY) / 2.0, W := MaxX - MinX, H := MaxY - MinY}

    AbsFloat<private>(Value : float)<computes> : float =
        if (Value < 0.0) then -Value else Value

    LargerOf<private>(A : float, B : float)<computes> : float =
        if (A > B) then A else B

    SmallerOf<private>(A : float, B : float)<computes> : float =
        if (A < B) then A else B
