class MovementTrace {
    static MaximumEntries := 512
    static CaptureHotkey := "^!F11"

    __New(movement, path, logger) {
        this.Movement := movement
        this.Path := path
        this.Logger := logger
        this.Enabled := false
        this.Saving := false
        this.Keys := ["w", "a", "s", "d", "Up", "Down", "Left", "Right"]
        this.CaptureCallback := ObjBindMethod(this, "MarkIncident")
    }

    Start() {
        if this.Enabled
            return true

        try this.SetCaptureHotkey(true)
        catch as error {
            this.Logger.Error("Could not register the movement trace hotkey: " error.Message)
            return false
        }

        this.Entries := []
        this.StartTick := A_TickCount
        this.LastSampleTick := this.StartTick
        this.IdleSamples := 0
        this.Enabled := true
        this.Movement.State.MovementTrace := this
        this.Record("trace started")
        this.LastSnapshot := this.ReadSnapshot(&suspect)
        this.Record(this.LastSnapshot)
        return true
    }

    Stop() {
        if !this.Enabled
            return

        this.Enabled := false
        this.Movement.State.MovementTrace := ""
        this.Entries := []
        this.SetCaptureHotkey(false)
    }

    SetCaptureHotkey(enabled) {
        HotIfWinActive RobloxContext.WindowSelector
        try Hotkey MovementTrace.CaptureHotkey, this.CaptureCallback, enabled ? "On" : "Off"
        finally HotIfWinActive
    }

    Record(event) {
        if !this.Enabled
            return

        this.Entries.Push("+" (A_TickCount - this.StartTick) "ms " event)
        if this.Entries.Length > MovementTrace.MaximumEntries
            this.Entries.RemoveAt(1)
    }

    Sample() {
        if !this.Enabled
            return

        sampleTick := A_TickCount
        sampleGap := sampleTick - this.LastSampleTick
        this.LastSampleTick := sampleTick
        if sampleGap >= 500
            this.Record("movement maintenance gap " sampleGap "ms")

        snapshot := this.ReadSnapshot(&suspect)
        if snapshot != this.LastSnapshot {
            this.Record(snapshot)
            this.LastSnapshot := snapshot
        }

        if !suspect {
            this.IdleSamples := 0
            return
        }

        ; Confirm that the hold persists across two maintenance ticks.
        this.IdleSamples += 1
        if this.IdleSamples = 2
            this.Save("movement still held after physical release")
    }

    ReadSnapshot(&suspect) {
        movement := this.Movement
        state := movement.State
        focused := movement.Context.IsActive()
        physical := ""
        logical := ""
        if focused {
            for key in this.Keys {
                if movement.IsDirectionHeld(key)
                    physical .= key " "
                if this.IsLogicallyHeld(key)
                    logical .= key " "
            }
        }

        tracked := ""
        pending := ""
        for key in movement.DirectionKeys {
            if movement.KeyPressed[key]
                tracked .= key " "
            if movement.WalkingResumeKeys.Has(key)
                pending .= key " "
        }

        suspect := focused && physical = ""
            && (logical != "" || movement.Activated || movement.SyntheticWHeld
                || movement.ArrowHeld != "" || movement.UpHeld || movement.DownHeld)

        inputs := focused ? " physical=[" RTrim(physical) "] logical=[" RTrim(logical) "]" : ""
        return "state focus=" focused inputs " mode=" movement.Configuration.Mode
            . " enabled=" state.Enabled " runEnabled=" movement.Configuration.Enabled
            . " typing=" state.TypingPaused " remap=" state.RemapBusy
            . " autoclickAllowed=" state.AbilityAutoclickEnabled " clickLoop=" state.FastClickLoopRunning
            . " run=" movement.Activated " block=" state.RunBlockActive
            . " direction=[" movement.ActiveDirection "] axis=[" movement.SessionAxis "]"
            . " tracked=[" RTrim(tracked) "] pendingResume=[" RTrim(pending) "]"
            . " forwardedW=" movement.WPressForwarded " syntheticW=" movement.SyntheticWHeld
            . " arrow=[" movement.ArrowHeld "] legacyUp=" movement.UpHeld " legacyDown=" movement.DownHeld
            . " suppressed=[" movement.SuppressedDirection "]"
    }

    IsLogicallyHeld(key) => GetKeyState(key)

    MarkIncident(*) {
        if this.Save("marked in Roblox with Ctrl+Alt+F11")
            TrayTip("Saved movement-trace.log.", "RL Macro Hub")
        KeyWait "F11"
    }

    Save(reason) {
        if !this.Enabled || this.Saving
            return false

        this.Saving := true
        try {
            this.Record("capture: " reason)
            this.Record(this.ReadSnapshot(&suspect))
            report := "RL Macro Hub movement trace | " FormatTime(, "yyyy-MM-dd HH:mm:ss") "`n"
            report .= "Capture: " reason "`n"
            report .= "physical = keyboard hook; logical = Windows; send = attempted macro output.`n`n"
            for entry in this.Entries.Clone()
                report .= entry "`n"

            ; Keep the previous report readable if writing the new one fails.
            file := FileOpen(this.Path ".tmp", "w", "UTF-8")
            try file.Write(report)
            finally file.Close()
            FileMove this.Path ".tmp", this.Path, true
            this.Logger.Info("Movement trace saved: " this.Path)
            return true
        } catch as error {
            this.Logger.Error("Could not save the movement trace: " error.Message)
            return false
        } finally {
            this.Saving := false
        }
    }

    OpenReport(*) {
        if FileExist(this.Path)
            Run('notepad.exe "' this.Path '"')
        else
            TrayTip("No movement trace has been saved yet.", "RL Macro Hub")
    }
}
