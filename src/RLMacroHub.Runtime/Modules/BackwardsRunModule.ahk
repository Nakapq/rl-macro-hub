class BackwardsRunModule {
    static DoubleTapWindowMs := 200
    static WalkingResumeDelayMs := 30

    __New(state, configuration, context, logger) {
        this.State := state
        this.Configuration := configuration
        this.Context := context
        this.Logger := logger
        this.DirectionKeys := ["w", "a", "s", "d"]
        this.DownHotkeyNames := Map()
        this.UpHotkeyNames := Map()
        this.DownCallbacks := Map()
        this.UpCallbacks := Map()
        this.TapResetCallbacks := Map()
        this.KeyPressed := Map()
        this.TapCounts := Map()
        for key in this.DirectionKeys {
            this.DownHotkeyNames[key] := key = "w" ? "$*w" : "$*~" key
            this.UpHotkeyNames[key] := key = "w" ? "$*w Up" : "$*~" key " Up"
            this.DownCallbacks[key] := ObjBindMethod(this, "OnDirectionDown", key)
            this.UpCallbacks[key] := ObjBindMethod(this, "OnDirectionUp", key)
            this.TapResetCallbacks[key] := ObjBindMethod(this, "ResetTap", key)
            this.KeyPressed[key] := false
            this.TapCounts[key] := 0
        }

        this.ForwardUpHotkeyName := "$*~w Up"
        this.ForwardUpCallback := ObjBindMethod(this, "OnWUp")
        this.RunBlockRegistered := false
        this.BlockKeyRoute := ""
        this.WalkingResumeCallback := ObjBindMethod(this, "ResumeWalkingMovement")
        this.WalkingResumeKeys := Map()
        this.RegisteredKeys := []
        this.ForwardUpRegistered := false
        this.Activated := false
        this.State.BackwardsRunActive := false
        this.ActiveDirection := ""
        this.SessionAxis := ""
        this.ArrowHeld := ""
        this.SuppressedDirection := ""
        this.DownHeld := false
        this.UpHeld := false
        this.SyntheticWHeld := false
        this.WPressForwarded := false
        this.LegacyStarted := false
        this.RecoveryDirection := ""
        this.RecoveryTapTick := 0
        this.Restarting := false
    }

    Register() {
        if !this.Configuration.Enabled
            return
        tracksW := this.TracksDirectionalW()
        keysToRegister := tracksW ? this.DirectionKeys : ["s"]
        HotIfWinActive RobloxContext.WindowSelector
        for key in keysToRegister {
            try {
                Hotkey this.DownHotkeyNames[key], this.DownCallbacks[key], "On"
                Hotkey this.UpHotkeyNames[key], this.UpCallbacks[key], "On"
                this.RegisteredKeys.Push(key)
            } catch as error {
                try Hotkey this.DownHotkeyNames[key], "Off"
                try Hotkey this.UpHotkeyNames[key], "Off"
                this.Logger.Error("Could not register backwards-run direction '" key "': " error.Message)
            }
        }

        if !tracksW {
            try {
                Hotkey this.ForwardUpHotkeyName, this.ForwardUpCallback, "On"
                this.ForwardUpRegistered := true
            } catch as error {
                this.Logger.Error("Could not register the backwards-run W release: " error.Message)
            }
        }
        HotIfWinActive
    }

    RegisterRunBlock(fallback) {
        try {
            ; Always pass the real F-up through, even if Roblox loses focus.
            Hotkey "$*~f Up", ObjBindMethod(this, "OnRunBlockKeyUp"), "On"
            ; A window-only hotkey lets the input hook dispatch without asking
            ; the runtime to evaluate a script condition on every F repeat.
            HotIfWinActive RobloxContext.WindowSelector
            Hotkey "$*f", ObjBindMethod(this, "OnRunBlockKeyDown", fallback), "On"
            this.RunBlockRegistered := true
        } catch as error {
            HotIf
            try Hotkey "$*~f Up", "Off"
            this.Logger.Error("Could not register run block: " error.Message)
        } finally {
            HotIfWinActive
        }
    }

    Unregister() {
        if this.RunBlockRegistered {
            HotIfWinActive RobloxContext.WindowSelector
            try Hotkey "$*f", "Off"
            HotIfWinActive
            try Hotkey "$*~f Up", "Off"
            this.RunBlockRegistered := false
            this.OnRunBlockKeyUp()
        }

        HotIfWinActive RobloxContext.WindowSelector
        for key in this.RegisteredKeys {
            try Hotkey this.DownHotkeyNames[key], "Off"
            try Hotkey this.UpHotkeyNames[key], "Off"
        }
        if this.ForwardUpRegistered
            try Hotkey this.ForwardUpHotkeyName, "Off"
        HotIfWinActive

        this.RegisteredKeys := []
        this.ForwardUpRegistered := false
        for key in this.DirectionKeys {
            try SetTimer this.TapResetCallbacks[key], 0
            this.KeyPressed[key] := false
        }
        try this.CancelWalkingResume()
        this.ResetTaps()
        this.LegacyStarted := false
        this.ReleaseOutputs()
    }

    Tick() {
        if this.State.RunBlockActive && (!this.IsRunBlockEnabled() || !this.IsBlockKeyDown(true))
            this.State.RunBlockActive := false

        ; Stop before reconciling directions: a missed release must not trigger
        ; a fresh arrow-down after focus loss, chat, or disablement.
        if !this.Context.IsActive()
            || !this.Configuration.Enabled
            || !this.State.Enabled
            || this.State.TypingPaused {
            try this.CancelWalkingResume()
            this.ResetTaps()
            this.LegacyStarted := false
            this.ReleaseOutputs()
            for key in this.DirectionKeys {
                if !this.IsDirectionHeld(key)
                    this.KeyPressed[key] := false
            }
            return
        }

        if this.Configuration.Mode = "Legacy" {
            isWPressed := this.IsDirectionHeld("w")
            if !isWPressed {
                this.LegacyStarted := false
                this.ReleaseOutputs()
            }

            if !this.IsDirectionHeld("s") {
                this.KeyPressed["s"] := false
                if this.Activated {
                    this.State.TraceMovement("maintenance observed legacy s release")
                    this.CompleteLegacyActivation()
                }
            }
        } else {
            this.MaintainMultiDirectionalSession()
        }
    }

    OnDirectionDown(key, *) {
        if this.KeyPressed[key] || this.Restarting
            return

        this.State.TraceMovement("direction down " key)
        if this.Configuration.Mode = "MultiDirectional" {
            ; The current press is already physically down. Check the previous
            ; tracked keys before including it, rather than waiting for Tick.
            previousDirectionHeld := false
            for direction in this.DirectionKeys {
                if this.KeyPressed[direction] && this.IsDirectionHeld(direction)
                    previousDirectionHeld := true
            }
            if this.Activated && !previousDirectionHeld {
                this.ResetTaps()
                this.ReleaseOutputs(true)
            }
            for direction in this.DirectionKeys {
                if this.KeyPressed[direction] && !this.IsDirectionHeld(direction)
                    this.OnDirectionUp(direction, "new key-down reconciliation")
            }
        }
        this.KeyPressed[key] := true

        if this.Configuration.Mode = "MultiDirectional" {
            if key = "w" {
                useWAsArrowRebind := BackwardsRunModule.ShouldUseWAsArrowRebind(
                    this.Activated,
                    this.SessionAxis,
                    this.SyntheticWHeld,
                    this.IsDirectionHeld("s"))
                this.WPressForwarded := !useWAsArrowRebind
                if this.WPressForwarded
                    this.SendMovementInput("{Blind}{w down}")
                else if this.SessionAxis = "horizontal" {
                    ; Keep the lateral session's synthetic W foundation intact.
                    ; Physical W controls forward movement through Up Arrow.
                    this.HoldDirectionalArrow("w")
                }
            }

            if this.Activated {
                if BackwardsRunModule.AxisForDirection(key) = this.SessionAxis {
                    if key != this.ActiveDirection
                        this.SwitchMultiDirectionalDirection(key)
                    this.TryRecoverDirection(key)
                } else {
                    this.RecoveryDirection := ""
                }
                return
            }

            if !BackwardsRunModule.CanActivate(
                this.State,
                this.Configuration,
                this.Context.IsActive(),
                false,
                false) {
                this.ResetTaps()
                return
            }

            this.TapCounts[key] += 1
            SetTimer this.TapResetCallbacks[key], -BackwardsRunModule.DoubleTapWindowMs
            if this.TapCounts[key] = 2 {
                try SetTimer this.TapResetCallbacks[key], 0
                this.ResetTap(key)
                this.ActivateMultiDirectional(key)
            }
            return
        }

        if key != "s"
            return

        isWPressed := this.IsDirectionHeld("w")
        if !BackwardsRunModule.CanActivate(
            this.State,
            this.Configuration,
            this.Context.IsActive(),
            isWPressed) {
            if !isWPressed
                this.LegacyStarted := false
            this.ReleaseOutputs()
            return
        }

        this.ActivateLegacy()
    }

    OnDirectionUp(key, source := "hotkey") {
        this.State.TraceMovement("direction up " key " via " source)
        this.KeyPressed[key] := false
        if this.WalkingResumeKeys.Has(key)
            this.WalkingResumeKeys.Delete(key)
        directionsRemainHeld := false
        if this.Configuration.Mode = "MultiDirectional" && this.Activated
            directionsRemainHeld := this.HasHeldDirection()

        wPressWasForwarded := false
        if key = "w" && this.Configuration.Mode = "MultiDirectional" {
            wPressWasForwarded := this.WPressForwarded
            this.WPressForwarded := false
            if BackwardsRunModule.ShouldTransferForwardedW(
                this.Activated,
                wPressWasForwarded,
                directionsRemainHeld) {
                ; Keep the existing logical W-down uninterrupted. Ownership
                ; changes from the released physical key to the session, which
                ; will emit the matching W-up when the final WASD key is released.
                this.SyntheticWHeld := true
                this.State.TraceMovement("w hold transferred to the active run")
            } else if wPressWasForwarded {
                try this.SendMovementInput("{Blind}{w up}")
            }
        }

        if !this.Activated {
            if key = "w" && this.ArrowHeld = "Up"
                this.ReleaseDirectionalArrow()
            else if key = "s" && this.ArrowHeld = "Down"
                this.ReleaseDirectionalArrow()
            return
        }

        if this.Configuration.Mode = "MultiDirectional" {
            if key = "s"
                && this.SessionAxis = "vertical"
                && this.SyntheticWHeld
                && this.IsDirectionHeld("w") {
                ; W was consumed as an arrow rebind while S owned the run.
                ; Transfer the existing logical W-down to that physical press
                ; so its eventual key-up is forwarded exactly once.
                this.SyntheticWHeld := false
                this.WPressForwarded := true
                this.State.TraceMovement("w hold transferred back to the physical key")
            }

            if !directionsRemainHeld {
                this.ReleaseOutputs()
                return
            }

            if key = "w" && this.SessionAxis = "horizontal" {
                if this.ArrowHeld = "Up"
                    this.ReleaseDirectionalArrow()
                return
            }

            if key = this.SuppressedDirection
                this.SuppressedDirection := ""

            if BackwardsRunModule.AxisForDirection(key) != this.SessionAxis
                return

            if this.ActiveDirection != key
                return

            oppositeDirection := BackwardsRunModule.OppositeDirection(key)
            if this.IsDirectionHeld(oppositeDirection)
                this.SwitchMultiDirectionalDirection(oppositeDirection)
            else {
                this.ActiveDirection := ""
                if this.SessionAxis = "vertical"
                    this.ReleaseDirectionalArrow()
            }
            return
        }

        if key = "s"
            this.CompleteLegacyActivation()
    }

    OnWUp(*) {
        if this.Configuration.Enabled && this.Configuration.Mode = "Legacy" {
            this.State.TraceMovement("legacy w up hotkey")
            this.LegacyStarted := false
            this.ReleaseOutputs()
        }
    }

    IsRunBlockEnabled() => this.Configuration.RunBlockEnabled && this.Configuration.Enabled

    CanRunBlock() => this.IsRunBlockEnabled()
        && this.State.BackwardsRunActive
        && this.State.Enabled && !this.State.TypingPaused && !this.State.RemapBusy
        && this.Context.IsActive()
        && (this.TracksDirectionalW()
            ? (this.WPressForwarded || this.SyntheticWHeld) && this.HasHeldDirection()
            : this.IsDirectionHeld("w") && this.IsDirectionHeld("s"))

    TracksDirectionalW() => this.Configuration.Mode = "MultiDirectional"

    OnRunBlockKeyDown(fallback, *) {
        if this.BlockKeyRoute = "run block"
            return
        if this.BlockKeyRoute = "" && !this.IsBlockKeyDown() && this.CanRunBlock() {
            this.BlockKeyRoute := "run block"
            this.OnRunBlock()
            return
        }

        ; A press that began outside a run keeps its original route until F-up.
        this.BlockKeyRoute := "normal"
        if IsObject(fallback) {
            fallback.Call()
        } else {
            SendEvent "{Blind}{f down}"
            if !this.IsBlockKeyDown(true)
                SendEvent "{Blind}{f up}"
        }
    }

    OnRunBlockKeyUp(*) {
        this.BlockKeyRoute := ""
        this.State.RunBlockActive := false
    }

    OnRunBlock(*) {
        this.State.TraceMovement("run block started")
        finishBlock := this.CanRunBlock()
        if finishBlock {
            this.SendMovementInput("{Blind}{w up}{w}")
            this.WaitAfterRunBlockTap()
            if this.TracksDirectionalW() && this.CanRunBlock()
                this.MaintainMultiDirectionalSession()
            finishBlock := this.CanRunBlock()
        }
        if finishBlock
            this.FinishRunBlock()
        else
            this.SendMovementInput("{Blind}{f down}")
        fHeld := this.IsBlockKeyDown(true)
        this.State.RunBlockActive := finishBlock && this.State.BackwardsRunActive && fHeld
        if !fHeld
            this.SendMovementInput("{Blind}{f up}")
        if finishBlock && !this.TracksDirectionalW() && !this.IsDirectionHeld("w")
            this.SendMovementInput("{Blind}{w up}")
    }

    FinishRunBlock() {
        blockInput := "{Blind}{w up}{f down}{w down}"
        if this.ActiveDirection = "w" {
            this.SendMovementInput(blockInput)
            return
        }

        ; W can send the run forward again. Tap Up to reestablish neutral,
        ; then reapply the held direction in the same input batch.
        arrow := this.TracksDirectionalW() ? this.ArrowHeld : (this.DownHeld ? "Down" : "")
        releaseMovement := arrow != "" ? "{" arrow " up}" : ""
        restoreMovement := arrow != "" ? "{" arrow " down}" : ""
        lateralKeys := []
        for key in ["a", "d"] {
            if key != this.SuppressedDirection && this.IsDirectionHeld(key) {
                lateralKeys.Push(key)
                releaseMovement .= "{" key " up}"
                restoreMovement .= "{" key " down}"
            }
        }
        this.SendMovementInput(blockInput releaseMovement "{Up}" restoreMovement)

        for key in lateralKeys {
            if !this.IsDirectionHeld(key)
                this.SendMovementInput("{Blind}{" key " up}")
        }
    }

    WaitAfterRunBlockTap() => DllCall("Sleep", "UInt", 10)

    IsBlockKeyDown(physical := false) => physical ? GetKeyState("f", "P") : GetKeyState("f")

    ResetRun(*) {
        if this.State.RunBlockActive
            || this.Configuration.Mode != "MultiDirectional"
            || !this.Configuration.Enabled || !this.State.Enabled
            || !this.Context.IsActive() || this.State.TypingPaused
            return
        Critical "On"
        try {
            this.State.TraceMovement("run reset hotkey")
            this.CancelWalkingResume()
            this.ResetTaps()
            this.LegacyStarted := false
            ; Keep real held movement, but discard all macro arrows and run
            ; ownership. A fresh double tap is required to start again.
            this.ReleaseOutputs(true)
        } finally {
            Critical "Off"
        }
    }

    TryRecoverDirection(key) {
        if this.State.RunBlockActive
            || !BackwardsRunModule.CanActivate(this.State, this.Configuration,
                this.Context.IsActive(), false, false) {
            this.RecoveryDirection := ""
            return
        }
        now := this.CurrentTick()
        if this.RecoveryDirection = key
            && now - this.RecoveryTapTick <= BackwardsRunModule.DoubleTapWindowMs {
            this.ActivateMultiDirectional(key, true)
            return
        }
        this.RecoveryDirection := key
        this.RecoveryTapTick := now
    }

    CurrentTick() => A_TickCount

    CancelWalkingResume() {
        if this.WalkingResumeKeys.Count
            this.State.TraceMovement("walking resume canceled")
        this.SetWalkingResumeTimer(0)
        this.WalkingResumeKeys.Clear()
    }

    OnRunCancel(skipS := false, *) {
        if this.State.RunBlockActive || this.Configuration.Mode != "MultiDirectional"
            return
        if !this.Activated {
            this.ResetTaps()
            return
        }

        this.ResetToWalkingState()
        this.ScheduleWalkingResume(skipS)
    }

    PrepareDash() {
        if this.State.RunBlockActive
            || this.Configuration.Mode != "MultiDirectional"
            || !this.Activated
            return ""

        aHeld := this.IsDirectionHeld("a")
        sHeld := this.IsDirectionHeld("s")
        if !this.Configuration.Enabled
            || !this.State.Enabled
            || this.State.TypingPaused
            || !this.Context.IsActive()
            || (!aHeld && !sHeld) {
            this.OnRunCancel(sHeld)
            return ""
        }

        this.ResetTaps()
        this.LegacyStarted := false
        ; Do not transfer synthetic W back to a held physical W here: W wins
        ; over A/S when Roblox selects a dash direction. Keep an existing
        ; backward arrow continuously held until the physical S release.
        this.ReleaseOutputs(false, sHeld && this.ArrowHeld = "Down")
        this.WPressForwarded := false
        this.ScheduleWalkingResume(sHeld)
        ; The coordinator sends this prefix and Q-down in one ordered batch.
        ; S is already physically held and is never released or re-pressed.
        ; Other physical directions resume after the existing walking delay.
        return "{w up}" (aHeld ? "{a down}" : "")
    }

    IsDirectionHeld(key) => GetKeyState(key, "P")

    SendMovementInput(keys) {
        ; Restoring a held Shift after a send can trigger Roblox's Shiftlock again.
        if SubStr(keys, 1, 7) != "{Blind}"
            keys := "{Blind!^#}" keys
        if IsObject(this.State.MovementTrace)
            this.State.TraceMovement("send " keys " focus=" this.Context.IsActive())
        try SendInput keys
        catch as error {
            this.State.TraceMovement("send failed " keys ": " error.Message)
            throw error
        }
    }

    ScheduleWalkingResume(skipS := false) {
        this.WalkingResumeKeys.Clear()
        for key in this.DirectionKeys {
            if (key != "s" || !skipS) && this.IsDirectionHeld(key)
                this.WalkingResumeKeys[key] := true
        }
        this.State.TraceMovement("walking resume scheduled for " this.WalkingResumeKeys.Count " key(s)")
        this.SetWalkingResumeTimer(-BackwardsRunModule.WalkingResumeDelayMs)
    }

    SetWalkingResumeTimer(delay) => SetTimer(this.WalkingResumeCallback, delay)

    ResetToWalkingState() {
        walkingArrowDirection := ""
        if this.Configuration.Mode = "MultiDirectional"
            && (this.Activated || this.ArrowHeld != "") {
            walkingArrowDirection := BackwardsRunModule.WalkingArrowDirection(
                this.ArrowHeld,
                this.IsDirectionHeld("w"),
                this.IsDirectionHeld("s"))
        }

        this.ResetTaps()
        this.LegacyStarted := false
        this.ReleaseOutputs(true, walkingArrowDirection != "")
        if walkingArrowDirection != ""
            this.HoldDirectionalArrow(walkingArrowDirection)
    }

    ResumeWalkingMovement(*) {
        pendingKeys := this.WalkingResumeKeys
        this.WalkingResumeKeys := Map()
        this.State.TraceMovement("walking resume fired with " pendingKeys.Count " key(s)")
        if this.Activated
            return
        if !this.Configuration.Enabled
            || !this.State.Enabled
            || !this.Context.IsActive()
            || this.State.TypingPaused
            return

        for key in this.DirectionKeys {
            if !pendingKeys.Has(key) || !this.IsDirectionHeld(key)
                continue

            try this.SendMovementInput("{Blind}{" key " down}")
            if key = "w" && this.Configuration.Mode = "MultiDirectional"
                this.WPressForwarded := true
        }
    }

    ActivateLegacy() {
        this.State.TraceMovement("legacy run activated")
        this.SetActivated(true)
        this.ActiveDirection := "s"
        try {
            if this.UpHeld {
                this.SendMovementInput("{Up up}")
                this.UpHeld := false
            }
            if !this.LegacyStarted {
                this.SendMovementInput("{Up}")
                this.LegacyStarted := true
            }
            this.DownHeld := true
            this.SendMovementInput("{Down down}")
        } catch as error {
            this.Logger.Error("Legacy backwards run input failed: " error.Message)
            this.LegacyStarted := false
            this.ReleaseOutputs()
        }
    }

    ActivateMultiDirectional(direction, restart := false) {
        if this.Restarting
            return
        Critical "On"
        this.Restarting := true
        try {
            this.State.TraceMovement("multi-directional run " (restart ? "restarted " : "activated ") direction)
            this.CancelWalkingResume()
            this.ReleaseOutputs()
            this.ResetTaps()
            this.SetActivated(true)
            this.ActiveDirection := direction
            this.SessionAxis := BackwardsRunModule.AxisForDirection(direction)

            ; W's second physical press starts the native mana run. The other
            ; directions reproduce that setup with a synthetic W tap and hold.
            if direction != "w" || restart {
                if restart
                    this.SendMovementInput("{w up}")
                this.SendMovementInput("{w}")
                Sleep 10
                this.SyntheticWHeld := direction != "w"
                this.SendMovementInput("{w down}")
                if direction = "w"
                    this.WPressForwarded := true
            }

            Sleep 10
            this.SendMovementInput("{Up}")

            if this.SessionAxis = "vertical" {
                if direction = "s"
                    this.SendMovementInput("{Down}")
                this.HoldDirectionalArrow(direction)
            } else {
                oppositeDirection := BackwardsRunModule.OppositeDirection(direction)
                if this.IsDirectionHeld(oppositeDirection) {
                    this.SendMovementInput("{" oppositeDirection " up}")
                    this.SuppressedDirection := oppositeDirection
                }
            }
        } catch as error {
            this.Logger.Error("Multi-directional '" direction "' run input failed: " error.Message)
            this.ReleaseOutputs()
        } finally {
            this.Restarting := false
            Critical "Off"
        }
    }

    MaintainMultiDirectionalSession() {
        for key in this.DirectionKeys {
            ; Recover the full ownership/arrow transition when a key-up event
            ; was missed, including walking arrows retained after cancellation.
            if this.KeyPressed[key] && !this.IsDirectionHeld(key)
                this.OnDirectionUp(key, "maintenance")
        }

        if !this.Activated
            return

        if this.SessionAxis = ""
            return this.ReleaseOutputs()

        if !this.HasHeldDirection()
            return this.ReleaseOutputs()

        if this.ActiveDirection = ""
            return

        if this.IsDirectionHeld(this.ActiveDirection)
            return

        oppositeDirection := BackwardsRunModule.OppositeDirection(this.ActiveDirection)
        if this.IsDirectionHeld(oppositeDirection)
            this.SwitchMultiDirectionalDirection(oppositeDirection)
        else {
            this.ActiveDirection := ""
            if this.SessionAxis = "vertical"
                this.ReleaseDirectionalArrow()
        }
    }

    SwitchMultiDirectionalDirection(direction) {
        if !this.Activated
            || BackwardsRunModule.AxisForDirection(direction) != this.SessionAxis
            || direction = this.ActiveDirection
            return

        Critical "On"
        try {
            if this.SessionAxis = "vertical" {
                this.HoldDirectionalArrow(direction)
            } else {
                previousDirection := this.ActiveDirection
                if this.SuppressedDirection = direction {
                    this.SendMovementInput("{" direction " down}")
                    this.SuppressedDirection := ""
                }

                if previousDirection != "" && this.IsDirectionHeld(previousDirection) {
                    this.SendMovementInput("{" previousDirection " up}")
                    this.SuppressedDirection := previousDirection
                }
            }
            this.ActiveDirection := direction
        } catch as error {
            this.Logger.Error("Multi-directional transition to '" direction "' failed: " error.Message)
            this.ReleaseOutputs()
        } finally {
            Critical "Off"
        }
    }

    HoldDirectionalArrow(direction) {
        arrow := direction = "w" ? "Up" : "Down"
        if this.ArrowHeld = arrow
            return

        if this.ArrowHeld != ""
            this.SendMovementInput("{" this.ArrowHeld " up}")

        this.ArrowHeld := arrow
        this.SendMovementInput("{" arrow " down}")
    }

    ReleaseDirectionalArrow() {
        if this.ArrowHeld = ""
            return

        arrow := this.ArrowHeld
        this.ArrowHeld := ""
        try this.SendMovementInput("{" arrow " up}")
    }

    HasHeldDirection() => BackwardsRunModule.AnyDirectionHeld(
        this.IsDirectionHeld("w"),
        this.IsDirectionHeld("a"),
        this.IsDirectionHeld("s"),
        this.IsDirectionHeld("d"))

    CompleteLegacyActivation() {
        this.ReleaseOutputs()
        if BackwardsRunModule.CanActivate(
            this.State,
            this.Configuration,
            this.Context.IsActive(),
            this.IsDirectionHeld("w")) {
            try {
                this.UpHeld := true
                this.SendMovementInput("{Up down}")
            } catch as error {
                this.Logger.Error("Legacy release input failed: " error.Message)
                this.ReleaseOutputs()
            }
        }
    }

    ReleaseOutputs(preservePhysicalMovement := false, preserveDirectionalArrow := false) {
        if this.Activated || this.SyntheticWHeld || this.ArrowHeld != ""
            || this.SuppressedDirection != "" || this.UpHeld || this.DownHeld {
            this.State.TraceMovement("cleanup preservePhysical=" preservePhysicalMovement
                " preserveArrow=" preserveDirectionalArrow " syntheticW=" this.SyntheticWHeld
                " arrow=[" this.ArrowHeld "] suppressed=[" this.SuppressedDirection "]")
        }
        this.RecoveryDirection := ""
        this.RecoveryTapTick := 0
        this.SetActivated(false)
        this.ActiveDirection := ""
        this.SessionAxis := ""
        if !preserveDirectionalArrow
            this.ReleaseDirectionalArrow()

        if this.SuppressedDirection != "" {
            suppressedDirection := this.SuppressedDirection
            this.SuppressedDirection := ""
            if this.IsDirectionHeld(suppressedDirection)
                try this.SendMovementInput("{" suppressedDirection " down}")
        }

        if this.DownHeld {
            this.DownHeld := false
            try this.SendMovementInput("{Down up}")
        }

        if this.UpHeld {
            this.UpHeld := false
            try this.SendMovementInput("{Up up}")
        }

        if this.SyntheticWHeld {
            this.SyntheticWHeld := false
            if BackwardsRunModule.ShouldReturnWToPhysicalInput(
                preservePhysicalMovement,
                this.IsDirectionHeld("w")) {
                ; G has already returned Roblox to walking. Keep the existing
                ; logical W-down and let the physical W-up release it normally.
                this.WPressForwarded := true
                this.State.TraceMovement("cleanup handed w back to the physical key")
            } else {
                try this.SendMovementInput("{w up}")
            }
        }
    }

    ResetTap(key, *) => this.TapCounts[key] := 0

    SetActivated(activated) {
        this.Activated := activated
        this.State.BackwardsRunActive := activated
        if !activated
            this.State.RunBlockActive := false
    }

    ResetTaps() {
        this.RecoveryDirection := ""
        this.RecoveryTapTick := 0
        for key in this.DirectionKeys {
            try SetTimer this.TapResetCallbacks[key], 0
            this.TapCounts[key] := 0
        }
    }

    static AxisForDirection(direction) => direction = "w" || direction = "s"
        ? "vertical"
        : (direction = "a" || direction = "d" ? "horizontal" : "")

    static OppositeDirection(direction) {
        switch direction {
            case "w": return "s"
            case "s": return "w"
            case "a": return "d"
            case "d": return "a"
            default: return ""
        }
    }

    static AnyDirectionHeld(wHeld, aHeld, sHeld, dHeld) =>
        wHeld || aHeld || sHeld || dHeld

    static ShouldTransferForwardedW(activated, wPressWasForwarded, directionRemainsHeld) =>
        activated && wPressWasForwarded && directionRemainsHeld

    static ShouldReturnWToPhysicalInput(preservePhysicalMovement, physicalWHeld) =>
        preservePhysicalMovement && physicalWHeld

    static WalkingArrowDirection(arrowHeld, wHeld, sHeld) {
        if arrowHeld = "Up" && wHeld
            return "w"
        if arrowHeld = "Down" && sHeld
            return "s"
        if wHeld
            return "w"
        if sHeld
            return "s"
        return ""
    }

    static ShouldUseWAsArrowRebind(activated, sessionAxis, syntheticWHeld, isSHeld) =>
        activated
        && (sessionAxis = "horizontal"
            || (sessionAxis = "vertical"
                && syntheticWHeld
                && isSHeld))

    static CanActivate(state, configuration, isRobloxActive, isWPressed, requireW := true) =>
        configuration.Enabled
        && state.Enabled
        && isRobloxActive
        && (!requireW || isWPressed)
        && !state.TypingPaused
        && !state.RemapBusy
}
