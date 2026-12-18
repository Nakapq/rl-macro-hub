#Requires AutoHotkey v2.0+
#Include "..\Infrastructure\HighResolutionWaiter.ahk"

DllCall("Winmm\timeBeginPeriod", "UInt", 1, "UInt")
frequency := 0
startCounter := 0
currentCounter := 0
DllCall("QueryPerformanceFrequency", "Int64*", &frequency)
DllCall("QueryPerformanceCounter", "Int64*", &startCounter)
nextClickCounter := startCounter
endCounter := startCounter + frequency
clickInterval := 1000.0 / 120.0
scheduledClicks := 0
waiter := HighResolutionWaiter()

while currentCounter < endCounter {
    DllCall("QueryPerformanceCounter", "Int64*", &currentCounter)
    if currentCounter >= nextClickCounter {
        scheduledClicks += 1
        nextClickCounter += frequency * clickInterval / 1000.0
        if currentCounter > nextClickCounter {
            DllCall("QueryPerformanceCounter", "Int64*", &nextClickCounter)
            nextClickCounter += frequency * clickInterval / 1000.0
        }
    }
    waiter.WaitUntil(nextClickCounter, frequency)
}

; A low CPS setting can wait hundreds of milliseconds between clicks.
; A runtime message should still be handled promptly during that wait.
messageHandledCounter := 0
messageStartCounter := 0
DllCall("QueryPerformanceCounter", "Int64*", &messageStartCounter)
messageDeadline := messageStartCounter + frequency * 0.3
SetTimer RecordMessageTime, -10
while !messageHandledCounter && currentCounter < messageDeadline {
    waiter.WaitUntil(messageDeadline, frequency)
    DllCall("QueryPerformanceCounter", "Int64*", &currentCounter)
}
Sleep -1

waiter.Dispose()
DllCall("Winmm\timeEndPeriod", "UInt", 1, "UInt")
messageDelayMs := (messageHandledCounter - messageStartCounter) * 1000 / frequency
FileAppend "scheduled-cps=" scheduledClicks "`nmessage-delay-ms=" Round(messageDelayMs, 2) "`n", "*"
if !messageHandledCounter || messageDelayMs >= 150
    ExitApp 1

RecordMessageTime() {
    global messageHandledCounter
    DllCall("QueryPerformanceCounter", "Int64*", &messageHandledCounter)
}
