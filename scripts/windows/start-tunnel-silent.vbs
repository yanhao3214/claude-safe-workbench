' Claude Safe Workbench - Silent Watchdog Daemon (Pure ASCII for wscript.exe)
' Keeps sing-box.exe alive in background; auto-restarts on unexpected exit.
' Reads paths from config\env.local.json if specified, otherwise uses repo defaults.
' Create "stop-tunnel.flag" in the tunnel directory to intentionally stop watchdog.

Option Explicit

Dim fso, shell, wmi, procs, proc, selfCount
Dim winScriptsDir, scriptsDir, repoRoot, envJsonPath
Dim tunnelDir, exePath, cfgPath, flagPath, logPath, cmd
Dim rapidRestarts, lastStartTick, nowTick, sleepMs

Set fso = CreateObject("Scripting.FileSystemObject")
Set shell = CreateObject("WScript.Shell")
Set wmi = GetObject("winmgmts:\\.\root\cimv2")

winScriptsDir = fso.GetParentFolderName(WScript.ScriptFullName)
scriptsDir = fso.GetParentFolderName(winScriptsDir)
repoRoot = fso.GetParentFolderName(scriptsDir)
envJsonPath = repoRoot & "\config\env.local.json"

Function ReadJsonStringValue(jsonText, keyName)
    Dim re, matches
    ReadJsonStringValue = ""
    Set re = New RegExp
    re.Pattern = """" & keyName & """\s*:\s*""([^""]*)"""
    re.IgnoreCase = True
    re.Global = False
    Set matches = re.Execute(jsonText)
    If matches.Count > 0 Then
        ReadJsonStringValue = Replace(matches(0).SubMatches(0), "\\", "\")
    End If
End Function

Function ResolveWorkbenchPath(rawVal)
    Dim v
    v = Trim(rawVal)
    If v = "" Then
        ResolveWorkbenchPath = ""
        Exit Function
    End If
    v = shell.ExpandEnvironmentStrings(v)
    If InStr(v, ":") = 0 And Left(v, 2) <> "\\" Then
        ResolveWorkbenchPath = fso.BuildPath(repoRoot, v)
    Else
        ResolveWorkbenchPath = v
    End If
End Function

tunnelDir = repoRoot
exePath = ""
cfgPath = ""

If fso.FileExists(envJsonPath) Then
    Dim tsEnv, envText, cfgTunnelDir, cfgExe, cfgFile
    Set tsEnv = fso.OpenTextFile(envJsonPath, 1, False)
    envText = tsEnv.ReadAll
    tsEnv.Close

    cfgTunnelDir = ResolveWorkbenchPath(ReadJsonStringValue(envText, "tunnelDir"))
    If cfgTunnelDir <> "" Then tunnelDir = cfgTunnelDir

    cfgExe = ResolveWorkbenchPath(ReadJsonStringValue(envText, "singBoxExePath"))
    If cfgExe <> "" Then exePath = cfgExe

    cfgFile = ResolveWorkbenchPath(ReadJsonStringValue(envText, "singBoxConfigPath"))
    If cfgFile <> "" Then cfgPath = cfgFile
End If

If exePath = "" Then
    If fso.FileExists(tunnelDir & "\bin\sing-box.exe") Then
        exePath = tunnelDir & "\bin\sing-box.exe"
    Else
        exePath = tunnelDir & "\sing-box.exe"
    End If
End If

If cfgPath = "" Then
    If fso.FileExists(repoRoot & "\config\sing-box.client.local.json") Then
        cfgPath = repoRoot & "\config\sing-box.client.local.json"
    Else
        cfgPath = tunnelDir & "\config.json"
    End If
End If

flagPath = tunnelDir & "\stop-tunnel.flag"
logPath = tunnelDir & "\watchdog.log"
cmd = """" & exePath & """ run -c """ & cfgPath & """"

' Single-instance guard: exit if another watchdog instance for this script is running
selfCount = 0
Set procs = wmi.ExecQuery("SELECT ProcessId, CommandLine FROM Win32_Process WHERE Name = 'wscript.exe'")
For Each proc In procs
    If Not IsNull(proc.CommandLine) Then
        If InStr(1, proc.CommandLine, WScript.ScriptFullName, vbTextCompare) > 0 Or InStr(1, proc.CommandLine, "start-tunnel-silent.vbs", vbTextCompare) > 0 Then
            selfCount = selfCount + 1
        End If
    End If
Next
If selfCount > 1 Then
    WScript.Quit 0
End If

Sub WriteLog(msg)
    On Error Resume Next
    Dim ts
    Set ts = fso.OpenTextFile(logPath, 8, True)
    ts.WriteLine Now() & " [Watchdog] " & msg
    ts.Close
    On Error GoTo 0
End Sub

Function IsSingBoxRunning()
    Dim sbProcs, p
    IsSingBoxRunning = False
    Set sbProcs = wmi.ExecQuery("SELECT ProcessId, ExecutablePath FROM Win32_Process WHERE Name = 'sing-box.exe'")
    For Each p In sbProcs
        If Not IsNull(p.ExecutablePath) Then
            If StrComp(p.ExecutablePath, exePath, vbTextCompare) = 0 Then
                IsSingBoxRunning = True
                Exit Function
            End If
        End If
    Next
End Function

If Not fso.FileExists(exePath) Or Not fso.FileExists(cfgPath) Then
    WriteLog "Missing sing-box binary or config: exe=" & exePath & " cfg=" & cfgPath
    WScript.Quit 1
End If

WriteLog "Watchdog started. exe=" & exePath & " cfg=" & cfgPath
rapidRestarts = 0

Do
    If fso.FileExists(flagPath) Then
        WriteLog "stop-tunnel.flag detected; watchdog pausing exit."
        WScript.Quit 0
    End If

    If IsSingBoxRunning() Then
        rapidRestarts = 0
        WScript.Sleep 5000
    Else
        lastStartTick = Timer
        WriteLog "Launching sing-box.exe (blocking watch mode)..."
        shell.Run cmd, 0, True

        If fso.FileExists(flagPath) Then
            WriteLog "sing-box.exe stopped while stop-tunnel.flag exists; exiting cleanly."
            WScript.Quit 0
        End If

        nowTick = Timer
        If (nowTick >= lastStartTick And (nowTick - lastStartTick) < 15) Or (nowTick < lastStartTick And (86400 - lastStartTick + nowTick) < 15) Then
            rapidRestarts = rapidRestarts + 1
        Else
            rapidRestarts = 0
        End If

        If rapidRestarts >= 5 Then
            sleepMs = 15000
        Else
            sleepMs = 3000
        End If
        WriteLog "sing-box.exe exited unexpectedly (rapidRestarts=" & rapidRestarts & "). Restarting in " & (sleepMs / 1000) & "s..."
        WScript.Sleep sleepMs
    End If
Loop
