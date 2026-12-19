Set fso = CreateObject("Scripting.FileSystemObject")
Set shell = CreateObject("WScript.Shell")
baseDir = fso.GetParentFolderName(WScript.ScriptFullName)
exePath = baseDir & "\target\release\baranghabispakai.exe"
portFile = baseDir & "\storage\framework\active-port.txt"

daemonMode = False
If WScript.Arguments.Count > 0 Then
    If LCase(WScript.Arguments(0)) = "--daemon" Then daemonMode = True
End If

If Not fso.FileExists(exePath) Then
    If Not daemonMode Then
        shell.Run "cmd /c cd /d """ & baseDir & """ && start-bhp.bat", 1, False
    End If
    WScript.Quit 0
End If

If daemonMode Then
    shell.CurrentDirectory = baseDir
    shell.Run """" & exePath & """ serve --no-browser", 0, False
    WScript.Quit 0
End If

' Double-click silent mode: open active URL if already running
On Error Resume Next
Set wmi = GetObject("winmgmts:\\.\root\cimv2")
Set procs = wmi.ExecQuery("SELECT ProcessId FROM Win32_Process WHERE Name = 'baranghabispakai.exe'")
If procs.Count > 0 Then
    activePort = "8765"
    If fso.FileExists(portFile) Then
        Set tf = fso.OpenTextFile(portFile, 1)
        If Not tf.AtEndOfStream Then
            rawPort = Trim(tf.ReadLine())
            If IsNumeric(rawPort) Then activePort = rawPort
        End If
        tf.Close
    End If
    shell.Run "cmd /c start """" ""http://localhost:" & activePort & "/""", 0, False
    WScript.Quit 0
End If
On Error GoTo 0

shell.CurrentDirectory = baseDir
shell.Run """" & exePath & """ serve", 0, False
