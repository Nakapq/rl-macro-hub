class StatusOverlay {
    static StateRowHeight := 19

    __New(state, configuration, context, logger) {
        this.State := state
        this.Configuration := configuration
        this.Context := context
        this.Logger := logger
        this.CompactRows := configuration.Width < 54
        this.StateFont := this.CompactRows ? "s6 Bold" : "s8 Bold"
        this.Window := ""
        this.StatusControl := ""
        this.CpsControl := ""
        this.RunStatusControl := ""
        this.RunBlockStatusControl := ""
        this.ShiftLockStatusControl := ""
    }

    Create() {
        if !this.Configuration.Enabled || !this.Configuration.ShowAutoclickerStatus
            return

        options := "+AlwaysOnTop -Caption +ToolWindow"
        if this.Configuration.ClickThrough
            options .= " +E0x20"

        try {
            innerWidth := Max(38, this.Configuration.Width - 2)
            cpsWidth := Max(34, this.Configuration.Width - 6)
            runY := this.Configuration.Height
            runBlockY := runY + StatusOverlay.StateRowHeight
            shiftLockY := runBlockY + StatusOverlay.StateRowHeight
            totalHeight := StatusOverlay.TotalHeight(this.Configuration.Height)
            this.Window := Gui(options, "RL Macro Hub Runtime")
            this.Window.MarginX := 0
            this.Window.MarginY := 0
            this.Window.BackColor := "4B2F1C"
            this.StatusControl := this.AddStateRow("Auto", 1, "D9B783")
            this.Window.AddProgress("x1 y20 w" innerWidth " h18 BackgroundCBA873 cCBA873 Range0-100", 100)
            this.Window.SetFont("s7 Bold c4A321F", "Garamond")
            this.CpsControl := this.Window.AddText("x3 y20 w" cpsWidth " h18 Center +0x200 +BackgroundTrans", "CPS: 0")
            this.RunStatusControl := this.AddStateRow("Run", runY, "B99162")
            this.RunBlockStatusControl := this.AddStateRow(this.CompactRows ? "Blk" : "Block", runBlockY, "CBA873")
            this.ShiftLockStatusControl := this.AddStateRow("Lock", shiftLockY, "B99162")
            this.Window.OnEvent("Close", (*) => this.Window.Hide())
            this.Window.Show("Hide w" this.Configuration.Width " h" totalHeight " NoActivate")
            this.Tick()
        } catch as error {
            this.Logger.Error("Status overlay creation failed: " error.Message)
            this.Window := ""
        }
    }

    AddStateRow(label, y, background) {
        innerWidth := Max(38, this.Configuration.Width - 2)
        statusWidth := this.CompactRows ? 18 : 24
        statusX := this.Configuration.Width - statusWidth - 2
        labelWidth := statusX - 3
        this.Window.AddProgress("x1 y" y " w" innerWidth " h18 Background" background " c" background " Range0-100", 100)
        this.Window.SetFont(this.CompactRows ? "s6 Bold c3E2818" : "s7 Bold c3E2818", "Garamond")
        this.Window.AddText("x2 y" y " w" labelWidth " h18 +0x200 +BackgroundTrans", label)
        this.Window.SetFont(this.StateFont " c8A2D24", "Garamond")
        return this.Window.AddText("x" statusX " y" y " w" statusWidth " h18 Right +0x200 +BackgroundTrans", "OFF")
    }

    Tick(*) {
        if !IsObject(this.Window)
            return

        this.UpdateStatus()
        this.Position()
    }

    UpdateStatus() {
        if this.State.Enabled && !this.State.AbilityAutoclickEnabled {
            this.StatusControl.SetFont("s6 Bold c8A5A20", "Garamond")
            this.StatusControl.Text := "HOLD"
        } else {
            this.UpdateStateControl(this.StatusControl, this.State.Enabled)
        }
        this.CpsControl.Text := "CPS: " this.State.CurrentCps
        this.UpdateStateControl(this.RunStatusControl, this.State.BackwardsRunActive)
        this.UpdateStateControl(this.RunBlockStatusControl, this.State.RunBlockActive)
        this.UpdateStateControl(this.ShiftLockStatusControl, this.State.ShiftLockActive)
    }

    UpdateStateControl(control, active) {
        status := active ? "ON" : "OFF"
        if control.Text = status
            return

        control.SetFont(this.StateFont (active ? " c3F6B3A" : " c8A2D24"), "Garamond")
        control.Text := status
    }

    Position() {
        if !this.Context.IsActive() || this.Context.IsMinimized() {
            this.Window.Hide()
            return
        }

        if !this.Context.TryGetBounds(&x, &y, &width, &height)
            return

        statusX := x + width - this.Configuration.RightOffset
        statusY := y + this.Configuration.TopOffset
        this.Window.Show(
            "x" statusX " y" statusY
            " w" this.Configuration.Width " h" StatusOverlay.TotalHeight(this.Configuration.Height)
            " NoActivate")
    }

    static TotalHeight(autoclickerHeight) =>
        autoclickerHeight + 3 * StatusOverlay.StateRowHeight

    Destroy() {
        if IsObject(this.Window) {
            this.Window.Destroy()
            this.Window := ""
        }
    }
}
