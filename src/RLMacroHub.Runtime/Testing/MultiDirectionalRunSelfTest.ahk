; Exercise the real state machine with fake physical keys and captured output.
; No hooks, window capture, or foreground input is needed.
class MultiDirectionalRunSelfTest {
    static Run() {
        this.TestMouseClicksDuringAutoclickHold()
        this.TestShiftLockRightClick()
        this.TestHeldSDash()
        this.TestWalkingDash()
        this.TestWalkingResumeAfterCancellation()
        this.TestMovementTrace()
        this.TestRunRecovery()
        this.TestRunResetBinding()
        this.TestRunBlock()
        this.TestRunBlockKeyRouting()
        this.TestRunBlockCancellationInputs()
        this.TestOtherRunBlockDirections()
        for direction in ["w", "a", "s", "d"] {
            run := this.CreateRun()
            this.DoubleTap(run, direction)
            this.Assert(run.Activated && run.State.BackwardsRunActive, direction " double tap starts a run")
            this.Assert(run.ActiveDirection = direction, "activation selects " direction)
            run.Press(direction)
            this.Assert(run.ActiveDirection = direction, "key repeat leaves direction unchanged")
            run.Release(direction)
            this.AssertReleased(run, "final " direction " release")
            run.Unregister()
        }

        for direction in ["w", "a", "s", "d"] {
            run := this.CreateRun()
            opposite := BackwardsRunModule.OppositeDirection(direction)
            this.DoubleTap(run, direction)
            run.Press(opposite)
            this.Assert(run.ActiveDirection = opposite, "opposite press takes priority")
            run.Release(opposite)
            this.Assert(run.Activated && run.ActiveDirection = direction, "opposite release falls back to held original")
            run.Release(direction)
            this.AssertReleased(run, "opposite transition cleanup")
            run.Unregister()
        }

        run := this.CreateRun()
        this.DoubleTap(run, "w")
        run.Press("a")
        run.Release("w")
        this.Assert(run.Activated && run.SyntheticWHeld, "released native W transfers to a remaining direction")
        run.Release("a")
        this.AssertReleased(run, "transferred W final release")
        run.Unregister()

        run := this.CreateRun()
        this.DoubleTap(run, "s")
        run.Press("w")
        run.Release("s")
        this.Assert(run.WPressForwarded && !run.SyntheticWHeld && run.ArrowHeld = "Up", "S-to-W transfers ownership back to physical W")
        run.Release("w")
        this.AssertReleased(run, "S-to-W final release")
        run.Unregister()

        run := this.CreateRun()
        this.DoubleTap(run, "a")
        run.Press("w")
        this.Assert(run.ArrowHeld = "Up" && !run.WPressForwarded, "lateral W is an arrow rebind")
        run.HeldKeys.Delete("w") ; Simulate a missed key-up callback.
        run.Tick()
        this.Assert(run.Activated && run.SyntheticWHeld && run.ArrowHeld = "", "missed lateral W release removes only the forward arrow")
        run.Release("a")
        this.AssertReleased(run, "lateral missed-release cleanup")
        run.Unregister()

        run := this.CreateRun()
        this.DoubleTap(run, "w")
        run.Press("d")
        run.HeldKeys.Delete("w")
        run.Tick()
        this.Assert(run.Activated && run.SyntheticWHeld && !run.WPressForwarded, "missed native W release transfers ownership")
        run.Release("d")
        this.AssertReleased(run, "missed native W final release")
        run.Unregister()

        for direction in ["w", "s"] {
            run := this.CreateRun()
            this.DoubleTap(run, direction)
            run.OnRunCancel()
            this.Assert(!run.Activated && run.ArrowHeld != "", "cancel preserves the held walking arrow")
            run.HeldKeys.Delete(direction)
            run.Tick()
            this.AssertReleased(run, "cancelled walking arrow missed key-up")
            run.ResumeWalkingMovement()
            this.AssertReleased(run, "late walking resume after key release")
            run.Unregister()
        }

        for reason in ["focus", "chat", "runtime", "module", "shutdown"] {
            run := this.CreateRun()
            run.Configuration.RunBlockEnabled := true
            this.DoubleTap(run, "s")
            run.Press("w")
            run.HeldKeys["f"] := true
            run.OnRunBlockKeyDown("")
            this.Assert(run.State.RunBlockActive, "cleanup should be tested with Runblock active")
            ; An unobserved W release would normally fall back to S. Cleanup
            ; must run first, without starting fresh movement in another app.
            run.HeldKeys.Delete("w")
            run.Sent := []
            switch reason {
                case "focus": run.Context.Active := false
                case "chat": run.State.TypingPaused := true
                case "runtime": run.State.Enabled := false
                case "module": run.Configuration.Enabled := false
            }
            if reason = "shutdown"
                run.Unregister()
            else
                run.Tick()
            this.AssertReleased(run, reason " cleanup")
            this.Assert(!run.State.RunBlockActive, reason " cleanup should clear Runblock")
            for keys in run.Sent
                this.Assert(!InStr(keys, " down}"), reason " cleanup must not start new movement")
            run.Unregister()
        }

        run := this.CreateRun()
        run.Press("s")
        run.Release("s")
        run.ResetTap("s") ; Deterministically simulate expiry of the tap window.
        run.Press("s")
        this.Assert(!run.Activated, "expired taps cannot activate")
        run.Release("s")
        run.State.RemapBusy := true
        this.DoubleTap(run, "a")
        this.Assert(!run.Activated, "remap blocks new activation")
        run.Release("a")
        run.State.RemapBusy := false
        this.DoubleTap(run, "a")
        run.State.RemapBusy := true
        run.Tick()
        this.Assert(run.Activated, "remap does not interrupt an existing run")
        run.Release("a")
        run.Unregister()

        run := this.CreateRun()
        this.DoubleTap(run, "a")
        run.OnRunCancel()
        run.Release("a")
        this.DoubleTap(run, "s")
        run.Sent := []
        run.ResumeWalkingMovement()
        this.Assert(run.Activated && run.Sent.Length = 0, "late walking resume cannot overwrite a newly activated run")
        run.Release("s")
        run.Unregister()
        FileAppend "Multi-directional movement regressions passed.`n", "*"
    }

    static TestMovementTrace() {
        run := this.CreateRun()
        trace := MovementTraceFixture(run, "", run.Logger)
        this.Assert(!trace.Enabled && !IsObject(run.State.MovementTrace), "movement diagnostics should default off")
        this.Assert(trace.Start(), "movement diagnostics should start when enabled")

        this.DoubleTap(run, "s")
        trace.Sample()
        trace.Sample()
        this.Assert(trace.Captures.Length = 0, "a physically held direction should not save a report")
        run.HeldKeys.Delete("s")
        run.Tick()
        trace.Sample()
        foundRelease := false
        for entry in trace.Entries {
            if InStr(entry, "direction up s via maintenance")
                foundRelease := true
        }
        this.Assert(foundRelease && trace.Captures.Length = 0,
            "the trace should record a missed key-up that maintenance successfully reconciles")

        run.OutputHeld["w"] := true
        trace.Sample()
        this.Assert(trace.Captures.Length = 0, "a single unmatched sample should not save a report")
        trace.Sample()
        trace.Sample()
        this.Assert(trace.Captures.Length = 1 && InStr(trace.Captures[1], "physical=[] logical=[w]"),
            "persistent logical W after release should save one automatic report")

        run.Context.Active := false
        trace.Sample()
        trace.Sample()
        this.Assert(trace.Captures.Length = 1 && !InStr(trace.Entries[trace.Entries.Length], "logical=["),
            "the trace should avoid sampling keyboard state outside Roblox")

        Loop MovementTrace.MaximumEntries + 1
            trace.Record("test entry " A_Index)
        this.Assert(trace.Entries.Length = MovementTrace.MaximumEntries
            && InStr(trace.Entries[1], "test entry 2"),
            "the trace should retain only its most recent entries")
        trace.Stop()
        this.Assert(!IsObject(run.State.MovementTrace), "turning diagnostics off should detach the recorder")
        run.Unregister()
    }

    static TestRunRecovery() {
        for direction in ["w", "a", "s", "d"] {
            run := this.CreateRun()
            this.DoubleTap(run, direction)
            keepAlive := BackwardsRunModule.AxisForDirection(direction) = "vertical" ? "a" : "s"
            run.Press(keepAlive)
            run.Release(direction)
            run.Press(direction)
            run.Press(direction) ; OS repeat, without a physical release.
            this.Assert(run.RecoveryCount = 0, "held key repeat must not recover")
            run.Release(direction)
            run.ScheduleWalkingResume()
            run.Clock += 100
            run.Press(direction)
            this.Assert(run.RecoveryCount = 1 && run.ActivationCount = 2
                && run.Activated && run.ActiveDirection = direction,
                "same-direction double tap restarts " direction " exactly once")
            this.Assert(!run.ResumePending, "recovery cancels pending walking restoration")
            run.Release(direction)
            run.Release(keepAlive)
            this.AssertReleased(run, direction " recovery final release")
            run.Unregister()
        }

        run := this.CreateRun()
        this.DoubleTap(run, "w")
        this.DoubleTap(run, "a")
        this.Assert(run.RecoveryCount = 0 && run.SessionAxis = "vertical", "cross-axis taps cannot replace the run")
        run.Release("a")
        run.Press("s")
        this.Assert(run.ActiveDirection = "s" && run.RecoveryCount = 0, "single opposite press switches without restart")
        run.Release("s")
        run.Clock += 201
        run.Press("s")
        this.Assert(run.RecoveryCount = 0, "slow taps cannot recover")
        run.Release("s")
        run.Clock += 100
        run.Press("s")
        this.Assert(run.RecoveryCount = 1 && run.ActiveDirection = "s", "recovery follows the requested current direction, not initial W")
        run.Release("s")
        run.Release("w")
        this.AssertReleased(run, "opposite recovery cleanup")
        run.Unregister()

        for reason in ["chat", "focus", "disabled", "remap"] {
            run := this.CreateRun()
            this.DoubleTap(run, "s")
            run.Press("a")
            run.Release("s")
            run.Press("s")
            run.Release("s")
            switch reason {
                case "chat": run.State.TypingPaused := true
                case "focus": run.Context.Active := false
                case "disabled": run.State.Enabled := false
                case "remap": run.State.RemapBusy := true
            }
            run.Press("s")
            this.Assert(run.RecoveryCount = 0, reason " blocks recovery")
            run.Unregister()
        }

        run := this.CreateRun()
        this.DoubleTap(run, "s")
        run.HeldKeys.Delete("s") ; Missed S-up, then a new press before Tick.
        run.Press("a")
        this.Assert(!run.Activated && run.TapCounts["a"] = 1,
            "a new press after all old keys were released must clear the stale session")
        run.Release("a")
        run.Press("a")
        this.Assert(run.Activated && run.SessionAxis = "horizontal", "fast fresh double tap can activate another axis")
        run.Release("a")
        this.AssertReleased(run, "fresh axis cleanup")
        run.Unregister()
    }

    static TestRunResetBinding() {
        configuration := RuntimeConfiguration.CreateDefault()
        this.Assert(configuration.BackwardsRun.ResetHotkey = "", "reset key defaults unbound")
        this.Assert(RuntimeConfiguration.IsValidRunResetHotkey("F8", configuration), "unused reset key is accepted")
        for invalid in ["w", "q", "LButton", "XButton1", "F25", "^F8"]
            this.Assert(!RuntimeConfiguration.IsValidRunResetHotkey(invalid, configuration), "invalid or conflicting reset is rejected: " invalid)
        configuration.Keybinds.Bindings.Push({Source: "F8", Target: "2"})
        this.Assert(!RuntimeConfiguration.IsValidRunResetHotkey("F8", configuration), "reset must not replace a remap")

        run := this.CreateRun()
        configuration := RuntimeConfiguration.CreateDefault()
        input := RunResetRegistrationFixture(run.State, configuration, run.Context,
            "", "", "", "", run, RuntimeSelfTestLogger())
        input.Register()
        this.Assert(!input.Captured.Has("$*~F8"), "unbound reset registers no key")
        configuration.BackwardsRun.ResetHotkey := "F8"
        input.Register()
        this.Assert(input.Captured.Has("$*~F8"), "configured reset registers its observer")
        this.DoubleTap(run, "s")
        run.ScheduleWalkingResume()
        run.TapCounts["a"] := 1
        input.Captured["$*~F8"].Call()
        this.AssertReleased(run, "explicit reset")
        this.Assert(!run.ResumePending && run.TapCounts["a"] = 0, "reset clears pending timers and taps")
        run.Press("s")
        this.Assert(!run.Activated, "held-key repeat after reset cannot reactivate")
        run.Release("s")
        this.DoubleTap(run, "d")
        this.Assert(run.Activated && run.ActiveDirection = "d", "reset permits a fresh run on another axis")
        run.State.TypingPaused := true
        run.ResetRun()
        this.Assert(run.Activated, "reset binding is inactive while typing")
        run.State.TypingPaused := false
        run.Release("d")
        run.Unregister()
    }

    static TestHeldSDash() {
        for running in [false, true] {
            configuration := RuntimeConfiguration.CreateDefault()
            run := this.CreateRun()
            if running
                this.DoubleTap(run, "s")
            else
                run.Press("s")
            input := HeldSDashTestInput(run.State, configuration, run.Context,
                "", "", "", "", run, RuntimeSelfTestLogger())
            run.Sent := []
            input.OnDashDown()
            this.Assert(!run.Activated && !run.State.BackwardsRunActive, "S dash ends macro run state")
            for keys in run.Sent
                this.Assert(!InStr(keys, "{s down}") && !InStr(keys, "{s up}")
                    && !InStr(keys, "{Down up}"), "Q-down must never interrupt or re-press backward movement")
            this.Assert(run.ArrowHeld = (running ? "Down" : ""),
                "S dash preserves an existing backward arrow without creating one while walking")
            run.Sent := []
            input.OnDashUp()
            this.Assert(run.Sent.Length = 1 && run.Sent[1] = "{Blind}{q up}",
                "Q-up must leave S and its existing arrow hold untouched")
            run.Sent := []
            if run.ResumeScheduleCount > 0
                run.ResumeWalkingMovement()
            this.Assert(run.Sent.Length = 0,
                "dash timer must not re-press the continuously held S key")
            this.Assert(run.ResumeScheduleCount = (running ? 1 : 0),
                "Q must schedule movement restoration only when leaving an active run")
            run.Release("s")
            this.AssertReleased(run, "physical S release after dash")
            run.Sent := []
            input.OnDashUp()
            run.ResumeWalkingMovement()
            this.Assert(run.Sent.Length = 1 && run.Sent[1] = "{Blind}{q up}",
                "releasing S before Q prevents both immediate and delayed S restoration")
            run.Unregister()
        }

        for reason in ["focus", "chat", "runtime", "module", "legacy", "newrun"] {
            configuration := RuntimeConfiguration.CreateDefault()
            run := this.CreateRun()
            run.Press("s")
            switch reason {
                case "focus": run.Context.Active := false
                case "chat": run.State.TypingPaused := true
                case "runtime": run.State.Enabled := false
                case "module": run.Configuration.Enabled := false
                case "legacy": run.Configuration.Mode := "Legacy"
                case "newrun": run.SetActivated(true)
            }
            input := HeldSDashTestInput(run.State, configuration, run.Context,
                "", "", "", "", run, RuntimeSelfTestLogger())
            run.Sent := []
            input.OnDashUp()
            this.Assert(run.Sent.Length = 1 && run.Sent[1] = "{Blind}{q up}",
                "Q release must not restore S during " reason)
            run.Unregister()
        }
    }

    static TestWalkingDash() {
        for heldKeys in [["a"], ["s"], ["a", "s"], ["w", "a"], ["w", "s"]] {
            configuration := RuntimeConfiguration.CreateDefault()
            run := this.CreateRun()
            for key in heldKeys
                run.Press(key)
            input := HeldSDashTestInput(run.State, configuration, run.Context,
                "", "", "", "", run, RuntimeSelfTestLogger())
            pendingTaps := run.TapCounts["a"] + run.TapCounts["s"]
            ; Also cover a walking arrow retained from an earlier cancellation.
            if run.IsDirectionHeld("s")
                run.HoldDirectionalArrow("s")
            arrow := run.ArrowHeld
            run.Sent := []
            input.OnDashDown()
            input.OnDashDown() ; Q repeat must also stay ordinary outside a run.
            input.OnDashUp()
            this.Assert(run.Sent.Length = 3
                && run.Sent[1] = "{Blind}{q down}"
                && run.Sent[2] = "{Blind}{q down}"
                && run.Sent[3] = "{Blind}{q up}",
                "walking A/S dash must emit only Q, with no directional input")
            this.Assert(run.ResumeScheduleCount = 0 && run.ArrowHeld = arrow
                && run.TapCounts["a"] + run.TapCounts["s"] = pendingTaps,
                "walking Q must leave arrows, pending taps, and movement timers untouched")
            for key in heldKeys
                run.Release(key)
            this.AssertReleased(run, "walking dash cleanup")
            run.Unregister()
        }
    }

    static TestWalkingResumeAfterCancellation() {
        run := this.CreateRun()
        run.OnRunCancel()
        run.Press("a")
        if run.ResumePending
            run.ResumeWalkingMovement()
        this.Assert(run.ResumeScheduleCount = 0 && run.Sent.Length = 0,
            "an idle cancel must not schedule or replay a later walking press")
        run.Unregister()

        run := this.CreateRun()
        this.DoubleTap(run, "a")
        run.Press("d")
        run.OnRunCancel()
        run.Release("a")
        run.Press("a")
        run.Press("s")
        run.Sent := []
        run.OnRunCancel()
        this.Assert(run.ResumeScheduleCount = 1, "another cancel while walking must leave the original timer alone")
        run.ResumeWalkingMovement()
        this.Assert(run.Sent.Length = 1 && run.Sent[1] = "{Blind}{d down}",
            "cancellation should restore only the uninterrupted hold from the run")
        run.ResumeWalkingMovement()
        this.Assert(run.Sent.Length = 1, "walking restoration should consume its pending keys")
        run.Unregister()
    }

    static TestMouseClicksDuringAutoclickHold() {
        for direction in ["w", "a", "s", "d"] {
            configuration := RuntimeConfiguration.CreateDefault()
            configuration.AbilitySlots.AutoclickerEnabled["2"] := false
            run := this.CreateRun()
            autoclicker := RuntimeSelfTestAutoclicker(configuration.Autoclicker)
            gate := RuntimeSelfTestGateMacro()
            ; Inactive context avoids reading real mouse state when unequipping.
            selection := AbilitySelectionController(run.State, configuration.AbilitySlots,
                RuntimeSelfTestContext(), autoclicker, RuntimeSelfTestLogger())
            input := InputCoordinator(run.State, configuration, run.Context, "",
                selection, gate, autoclicker, run, RuntimeSelfTestLogger())
            this.DoubleTap(run, direction)
            selection.Select("2")
            this.Assert(!run.State.AbilityAutoclickEnabled, "paused ability enters autoclick HOLD")
            run.Sent := []
            run.State.TypingPaused := true
            input.OnPhysicalLeftDown()
            this.Assert(run.Activated && run.State.BackwardsRunActive
                && run.ActiveDirection = direction && run.Sent.Length = 0,
                "M1 during HOLD preserves " direction " run and movement output")
            this.Assert(run.State.PhysicalLButtonDown && !run.State.TypingPaused
                && gate.CancelCaptureCount = 1 && autoclicker.StartCount = 1,
                "HOLD click still tracks physical input and clears chat capture")
            input.OnPhysicalLeftUp()
            this.Assert(run.Activated && !run.State.PhysicalLButtonDown
                && run.State.LastPhysicalDownTick = 0,
                "HOLD mouse release preserves run and clears mouse tracking")

            selection.Select("2")
            this.Assert(run.State.AbilityAutoclickEnabled, "unequipping leaves HOLD")
            input.OnPhysicalLeftDown()
            this.Assert(!run.Activated && !run.State.BackwardsRunActive,
                "M1 after leaving HOLD cancels the run")
            input.OnPhysicalLeftUp()
            run.Release(direction)
            this.AssertReleased(run, "M1 normal cancellation cleanup")

            this.DoubleTap(run, direction)
            selection.Select("2")
            run.State.ShiftLockActive := true
            run.Sent := []
            startCount := autoclicker.StartCount
            input.MouseRunCancelCallback.Call()
            this.Assert(run.Activated && run.State.BackwardsRunActive
                && run.ActiveDirection = direction && run.Sent.Length = 0,
                "M2 during HOLD preserves " direction " run and movement output")
            this.Assert(!run.State.PhysicalLButtonDown && autoclicker.StartCount = startCount,
                "M2 must not change M1 tracking or start autoclicking")
            selection.Select("2")
            input.MouseRunCancelCallback.Call()
            this.Assert(!run.Activated && !run.State.BackwardsRunActive,
                "M2 after leaving HOLD cancels the run")
            run.Release(direction)
            this.AssertReleased(run, "M2 normal cancellation cleanup")

            this.DoubleTap(run, direction)
            selection.Select("2")
            input.OnRunCancelInput()
            this.Assert(!run.Activated, "G/V cancellation still works during HOLD")
            run.Release(direction)
            this.AssertReleased(run, "other cancellation cleanup during HOLD")
            run.Unregister()
        }
    }

    static TestShiftLockRightClick() {
        configuration := RuntimeConfiguration.CreateDefault()
        run := this.CreateRun()
        logger := RuntimeSelfTestLogger()
        autoclicker := RuntimeSelfTestAutoclicker(configuration.Autoclicker)
        selection := AbilitySelectionController(run.State, configuration.AbilitySlots,
            RuntimeSelfTestContext(), autoclicker, logger)
        input := InputCoordinator(run.State, configuration, run.Context, "",
            selection, RuntimeSelfTestGateMacro(), autoclicker, run, logger)
        keybinds := RuntimeSelfTestKeybinds(run.State, configuration.Keybinds,
            run.Context, { Configuration: configuration }, selection, logger)
        this.DoubleTap(run, "w")
        input.MouseRunCancelCallback.Call("$*~RButton")
        this.Assert(run.Activated, "M2 with Shiftlock off and no equipped item should preserve the run")

        input.AbilityCallback.Call("*~=")
        input.AbilityUpCallback.Call("*~= Up")
        input.MouseRunCancelCallback.Call("$*~RButton")
        this.Assert(run.State.SelectedAbilitySlot = "=" && !run.Activated,
            "M2 with Shiftlock off and an equipped item should cancel when autoclicking is allowed")
        run.Release("w")

        keybinds.Handle({ Source: "x", Target: "=" })
        this.Assert(run.State.SelectedAbilitySlot = "" && run.State.AbilityAutoclickEnabled,
            "a remap to the equipped slot should unequip it and allow autoclicking")
        this.DoubleTap(run, "w")
        input.MouseRunCancelCallback.Call("$*~RButton")
        this.Assert(run.Activated, "M2 should preserve the run after a remap unequips the item")
        run.State.ShiftLockActive := true
        input.MouseRunCancelCallback.Call("$*~RButton")
        this.Assert(!run.Activated, "M2 with Shiftlock on and no equipped item should cancel the run")
        run.Release("w")

        run.State.ShiftLockActive := false
        this.DoubleTap(run, "w")
        input.OnPhysicalLeftDown()
        this.Assert(!run.Activated, "M1 with Shiftlock off and no equipped item should cancel the run")
        input.OnPhysicalLeftUp()
        run.Release("w")
        this.AssertReleased(run, "Shiftlock click cleanup")
        run.Unregister()
    }

    static CreateRun() => MultiDirectionalRunFixture(RuntimeState(true),
        RuntimeConfiguration.CreateDefault().BackwardsRun,
        MultiDirectionalRunTestContext(), MultiDirectionalRunTestLogger())

    static DoubleTap(run, key) {
        run.Press(key)
        run.Release(key)
        run.Press(key)
    }

    static AssertReleased(run, reason) {
        this.Assert(!run.Activated && !run.State.BackwardsRunActive
            && !run.SyntheticWHeld && run.ArrowHeld = ""
            && !run.UpHeld && !run.DownHeld && run.SuppressedDirection = "",
            reason " must release macro output and HUD state")
        for key in ["w", "Up", "Down"]
            this.Assert(!run.OutputHeld.Get(key, false), reason " must emit the matching " key " release")
    }

    static TestRunBlock() {
        run := this.CreateRun()
        realRun := BackwardsRunModule(RuntimeState(true), run.Configuration, run.Context, run.Logger)
        this.Assert(Type(realRun.IsBlockKeyDown()) = "Integer" && Type(realRun.IsBlockKeyDown(true)) = "Integer",
            "logical and physical F-key queries should both work on this AutoHotkey version")
        this.Assert(!run.Configuration.RunBlockEnabled, "run block should default off")
        run.Configuration.RunBlockEnabled := true
        run.Press("w")
        this.Assert(!run.CanRunBlock(), "a single W press should pass F through while the run is off")
        run.Release("w")
        run.Press("w")
        this.Assert(run.State.BackwardsRunActive, "the second W press should turn the run on")
        run.Configuration.RunBlockEnabled := false
        this.Assert(!run.CanRunBlock(), "disabled run block should pass F through during a run")
        run.Configuration.RunBlockEnabled := true
        run.State.TypingPaused := true
        this.Assert(!run.CanRunBlock(), "chat should pass F through")
        run.State.TypingPaused := false
        run.Context.Active := false
        this.Assert(!run.CanRunBlock(), "run block should only activate in Roblox")
        run.Context.Active := true
        run.State.RemapBusy := true
        this.Assert(!run.CanRunBlock(), "an active remap should pass F through")
        run.State.RemapBusy := false
        this.Assert(run.CanRunBlock(), "an active run with W held should trigger run block")
        run.HeldKeys["f"] := true
        for holdMs in [0, 500] {
            run.Clock += holdMs
            run.Sent := []
            run.OnRunBlock()
            this.Assert(run.Sent.Length = 3 && run.Sent[1] = "{Blind}{w up}{w}"
                && run.Sent[2] = "wait" && run.Sent[3] = "{Blind}{w up}{f down}{w down}",
                "run block should always send a fresh W tap before the chord")
        }
        this.Assert(run.WPressForwarded && run.State.BackwardsRunActive,
            "run block should preserve W ownership and active run state")

        run.OnRunBlockKeyUp()
        run.AfterRunBlockTap := ObjBindMethod(run, "OnRunCancel")
        run.Sent := []
        run.OnRunBlock()
        this.Assert(run.Sent.Length = 3 && run.Sent[1] = "{Blind}{w up}{w}"
            && run.Sent[2] = "wait" && run.Sent[3] = "{Blind}{f down}",
            "a run canceled during the tap should pass F through without reasserting W in the chord")
        this.Assert(run.IsDirectionHeld("w") && !run.CanRunBlock() && !run.State.RunBlockActive,
            "canceling the run should pass F through and clear Runblock even while W is still held")
        run.Sent := []
        run.OnRunBlock()
        this.Assert(run.Sent.Length = 1 && run.Sent[1] = "{Blind}{f down}",
            "a run canceled before the hotkey callback should forward only F")
        run.Configuration.Enabled := false
        this.Assert(!run.CanRunBlock(), "run block should pass F through when Backwards Run is disabled")
        run.Release("w")
        run.Unregister()

        run := this.CreateRun()
        run.Configuration.RunBlockEnabled := true
        this.DoubleTap(run, "w")
        run.Press("a")
        run.HeldKeys["f"] := true
        run.AfterRunBlockTap := () => run.HeldKeys.Delete("w")
        run.OnRunBlock()
        this.Assert(run.State.BackwardsRunActive && run.OutputHeld.Get("w", false),
            "a continuing run should regain its W hold when W is released during the tap")
        this.Assert(run.Sent[run.Sent.Length] = "{Blind}{w up}{f down}{w down}{a up}{Up}{a down}",
            "run block should restore held A after W is released")
        run.Release("a")
        this.AssertReleased(run, "continued run after run block")
        run.Unregister()

        run := this.CreateRun()
        run.Configuration.RunBlockEnabled := true
        run.Configuration.Mode := "Legacy"
        run.HeldKeys["w"] := true
        this.Assert(!run.CanRunBlock(), "holding W alone in Legacy mode should pass F through")
        run.Press("s")
        this.Assert(run.State.BackwardsRunActive && run.CanRunBlock(),
            "Legacy mode should intercept F when its run state is on")
        run.Sent := []
        run.HeldKeys["f"] := true
        run.OnRunBlock()
        this.Assert(run.Sent.Length = 3
            && run.Sent[3] = "{Blind}{w up}{f down}{w down}{Down up}{Up}{Down down}",
            "Legacy run block should restore the Down Arrow after neutral")
        run.Release("s")
        this.Assert(!run.CanRunBlock(), "Legacy mode should pass F through when its run state turns off")
        run.Unregister()
    }

    static TestRunBlockKeyRouting() {
        run := this.CreateRun()
        run.Configuration.RunBlockEnabled := true
        fallback := () => run.Sent.Push("F fallback")
        run.HeldKeys["f"] := true
        run.OnRunBlockKeyDown(fallback)
        this.Assert(run.Sent.Length = 1 && run.Sent[1] = "F fallback" && !run.State.RunBlockActive,
            "F outside a run should use its configured binding and leave Runblock off")

        this.DoubleTap(run, "w")
        run.Sent := []
        run.OnRunBlockKeyDown(fallback)
        this.Assert(run.Sent.Length = 1 && run.Sent[1] = "F fallback" && !run.State.RunBlockActive,
            "an F press that began while walking should keep its original route and leave Runblock off")

        run.OnRunBlockKeyUp()
        run.Sent := []
        run.BlockKeyDown := true
        run.OnRunBlockKeyDown(fallback)
        this.Assert(run.Sent.Length = 1 && run.Sent[1] = "F fallback", "an F held before Roblox gained focus should not start a block on repeat")
        run.BlockKeyDown := false

        run.OnRunBlockKeyUp()
        run.Sent := []
        Loop 5
            run.OnRunBlockKeyDown(fallback)
        this.Assert(run.Sent.Length = 3 && run.Sent[1] = "{Blind}{w up}{w}"
            && run.Sent[2] = "wait" && run.Sent[3] = "{Blind}{w up}{f down}{w down}",
            "holding F should execute the W and F sequence only once")
        this.Assert(run.State.RunBlockActive, "F during an active run should turn Runblock on")

        run.HeldKeys.Delete("f")
        run.OnRunBlockKeyUp()
        this.Assert(!run.State.RunBlockActive && run.State.BackwardsRunActive,
            "releasing F should turn Runblock off while the run continues")
        run.HeldKeys["f"] := true
        run.OnRunBlockKeyDown(fallback)
        this.Assert(run.State.RunBlockActive, "a fresh F press should turn Runblock on again")

        run.OnRunCancel()
        this.Assert(run.State.RunBlockActive && run.State.BackwardsRunActive,
            "cancellation during Runblock should leave both states on")
        run.Release("w")
        this.Assert(!run.State.RunBlockActive, "the final movement release should clear Runblock while F stays held")
        this.AssertReleased(run, "Runblock final movement release")
        run.Sent := []
        run.OnRunBlockKeyDown(fallback)
        this.Assert(run.Sent.Length = 0, "ending the run must not reroute repeats from a held block key")
        run.OnRunBlockKeyUp()
        run.OnRunBlockKeyDown(fallback)
        this.Assert(run.Sent.Length = 1 && run.Sent[1] = "F fallback", "a fresh F press after run cancellation should use its original route")
        run.Unregister()
    }

    static TestRunBlockCancellationInputs() {
        configuration := RuntimeConfiguration.CreateDefault()
        run := this.CreateRun()
        run.Configuration.RunBlockEnabled := true
        run.State.ShiftLockActive := true
        input := HeldSDashTestInput(run.State, configuration, run.Context, "",
            "", RuntimeSelfTestGateMacro(), RuntimeSelfTestAutoclicker(configuration.Autoclicker),
            run, RuntimeSelfTestLogger())
        this.DoubleTap(run, "s")
        run.HeldKeys["f"] := true
        run.OnRunBlockKeyDown("")
        this.Assert(run.State.RunBlockActive, "F should start Runblock during the S run")

        run.Sent := []
        input.RunCancelCallback.Call("$*~g")
        input.RunCancelCallback.Call("$*~v")
        input.OnPhysicalLeftDown()
        input.OnPhysicalLeftUp()
        input.MouseRunCancelCallback.Call("$*~RButton")
        input.RunResetCallback.Call()
        run.TryRecoverDirection("s")
        run.TryRecoverDirection("s")
        this.Assert(run.State.BackwardsRunActive && run.State.RunBlockActive
            && run.Sent.Length = 0 && !run.ResumePending && run.ActivationCount = 1,
            "cancellation inputs, manual reset, and run recovery should preserve the run and its output during Runblock")

        input.OnDashDown()
        input.OnDashUp()
        this.Assert(run.State.BackwardsRunActive && run.State.RunBlockActive && run.ArrowHeld = "Down"
            && run.Sent.Length = 2 && run.Sent[1] = "{Blind}{q down}" && run.Sent[2] = "{Blind}{q up}"
            && !run.ResumePending,
            "Q should pass through without changing movement output or canceling Runblock")

        run.HeldKeys.Delete("f")
        run.OnRunBlockKeyUp()
        input.RunCancelCallback.Call("$*~g")
        this.Assert(!run.State.BackwardsRunActive && run.ResumePending,
            "ordinary cancellation should resume after F is released")
        run.Release("s")
        this.AssertReleased(run, "Runblock cancellation cleanup")
        run.Unregister()
    }

    static TestOtherRunBlockDirections() {
        for direction in ["a", "s", "d"] {
            run := this.CreateRun()
            run.Configuration.RunBlockEnabled := true
            run.Press(direction)
            this.Assert(!run.CanRunBlock(), "F should pass through while walking with " direction)
            run.Release(direction)
            run.Press(direction)
            this.Assert(run.CanRunBlock(), "F should trigger run block while running with " direction)

            run.Sent := []
            run.HeldKeys["f"] := true
            run.OnRunBlock()
            directionInput := direction = "s"
                ? "{Down up}{Up}{Down down}"
                : "{" direction " up}{Up}{" direction " down}"
            this.Assert(run.Sent.Length = 3
                && run.Sent[1] = "{Blind}{w up}{w}"
                && run.Sent[2] = "wait"
                && run.Sent[3] = "{Blind}{w up}{f down}{w down}" directionInput,
                "run block should return to neutral and restore " direction " in the W chord batch")
            this.Assert(run.State.BackwardsRunActive && run.SyntheticWHeld && run.OutputHeld.Get("w", false),
                "run block should preserve the synthetic W hold for " direction)
            this.Assert(direction != "s" || run.OutputHeld.Get("Down", false),
                "run block should leave the backward arrow held")
            run.Release(direction)
            this.AssertReleased(run, "run block with " direction)
            run.Unregister()
        }

        run := this.CreateRun()
        run.Configuration.RunBlockEnabled := true
        this.DoubleTap(run, "a")
        run.Press("d")

        run.Sent := []
        run.HeldKeys["f"] := true
        run.AfterRunBlockTap := () => run.HeldKeys.Delete("d")
        run.OnRunBlock()
        this.Assert(run.Sent.Length = 4 && run.Sent[1] = "{Blind}{w up}{w}"
            && run.Sent[2] = "wait" && run.Sent[3] = "{a down}"
            && run.Sent[4] = "{Blind}{w up}{f down}{w down}{a up}{Up}{a down}",
            "the W chord should restore the direction still held after the pause")
        this.Assert(run.ActiveDirection = "a", "run should fall back to held A")

        run.Sent := []
        run.AfterRunBlockTap := () => run.HeldKeys.Delete("a")
        run.OnRunBlock()
        this.Assert(run.Sent.Length = 3 && run.Sent[1] = "{Blind}{w up}{w}"
            && run.Sent[2] = "wait" && run.Sent[3] = "{Blind}{f down}",
            "releasing the last direction during the wait should pass F through without reasserting W")
        run.OnDirectionUp("a")
        this.AssertReleased(run, "opposite direction fallback after run block")
        run.Unregister()
    }

    static Assert(condition, message) => RuntimeSelfTest.Assert(condition, message)
}

class MultiDirectionalRunFixture extends BackwardsRunModule {
    __New(args*) {
        super.__New(args*)
        this.HeldKeys := Map()
        this.Sent := []
        this.OutputHeld := Map()
        this.ResumeScheduleCount := 0
        this.ResumePending := false
        this.Clock := 1000
        this.ActivationCount := 0
        this.RecoveryCount := 0
    }

    IsDirectionHeld(key) => this.HeldKeys.Get(key, false)

    BlockKeyDown := false
    IsBlockKeyDown(physical := false) => physical ? this.HeldKeys.Get("f", false) : this.BlockKeyDown

    AfterRunBlockTap := (*) => 0
    WaitAfterRunBlockTap() {
        this.Sent.Push("wait")
        this.AfterRunBlockTap.Call()
    }

    CurrentTick() => this.Clock

    ActivateMultiDirectional(direction, restart := false) {
        this.ActivationCount += 1
        if restart
            this.RecoveryCount += 1
        super.ActivateMultiDirectional(direction, restart)
    }

    SendMovementInput(keys) {
        this.Sent.Push(keys)
        position := 1
        while position := RegExMatch(keys, "\{(w|Up|Down) (down|up)\}", &match, position) {
            this.OutputHeld[match[1]] := match[2] = "down"
            position += match.Len
        }
    }

    SetWalkingResumeTimer(delay) {
        this.ResumePending := delay != 0
        if this.ResumePending
            this.ResumeScheduleCount += 1
        ; The test explicitly advances this callback, without a live timer.
    }

    Press(key) {
        this.HeldKeys[key] := true
        this.OnDirectionDown(key)
    }

    Release(key) {
        this.HeldKeys.Delete(key)
        this.OnDirectionUp(key)
    }
}

class MultiDirectionalRunTestContext {
    Active := true
    IsActive() => this.Active
}

class MovementTraceFixture extends MovementTrace {
    Captures := []
    IsLogicallyHeld(key) => this.Movement.OutputHeld.Get(key, false)

    SetCaptureHotkey(enabled) {
    }

    Save(reason) => this.Captures.Push(this.ReadSnapshot(&suspect))
}

class HeldSDashTestInput extends InputCoordinator {
    SendDashInput(keys) => this.BackwardsRun.Sent.Push(keys)
}

class MultiDirectionalRunTestLogger {
    Error(message) => RuntimeSelfTest.Assert(false, message)
}

class RunResetRegistrationFixture extends InputCoordinator {
    Captured := Map()
    RegisterOne(name, callback) => this.Captured[name] := callback
    StartShiftObserver() {
    }
}
