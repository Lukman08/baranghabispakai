Option Explicit

Dim shell, fso, folder, serverPath, logsDir, fwDir, errorLogPath, activeFilePath
Set shell = CreateObject("WScript.Shell")
Set fso = CreateObject("Scripting.FileSystemObject")

folder = fso.GetParentFolderName(WScript.ScriptFullName)
serverPath = fso.BuildPath(fso.BuildPath(folder, "bootstrap"), "server.ps1")
logsDir = fso.BuildPath(fso.BuildPath(folder, "storage"), "logs")
fwDir = fso.BuildPath(fso.BuildPath(folder, "storage"), "framework")
errorLogPath = fso.BuildPath(logsDir, "startup-error.log")
activeFilePath = fso.BuildPath(fwDir, "active-port.txt")

Function HttpGetText(url, timeoutMs)
    On Error Resume Next
    Dim req
    Set req = CreateObject("WinHttp.WinHttpRequest.5.1")
    If Err.Number <> 0 Then
        Err.Clear
        Set req = CreateObject("MSXML2.ServerXMLHTTP.6.0")
    End If
    If Err.Number <> 0 Then
        HttpGetText = ""
        Exit Function
    End If
    req.SetTimeouts timeoutMs, timeoutMs, timeoutMs, timeoutMs
    Err.Clear
    req.Open "GET", url, False
    req.Send
    If Err.Number = 0 Then
        If req.Status = 200 Then
            HttpGetText = req.ResponseText
            Exit Function
        End If
    End If
    Err.Clear
    HttpGetText = ""
End Function

Function ExtractJsonStringField(jsonText, fieldName)
    Dim token, startPos, endPos
    token = """" & fieldName & """:"""
    startPos = InStr(1, jsonText, token, vbTextCompare)
    If startPos = 0 Then
        ExtractJsonStringField = ""
        Exit Function
    End If
    startPos = startPos + Len(token)
    endPos = InStr(startPos, jsonText, """", vbBinaryCompare)
    If endPos <= startPos Then
        ExtractJsonStringField = ""
        Exit Function
    End If
    ExtractJsonStringField = Mid(jsonText, startPos, endPos - startPos)
End Function

Function IsBhpServerResponse(text)
    If Len(text) = 0 Then
        IsBhpServerResponse = False
    ElseIf InStr(1, text, """app"":""baranghabispakai""", vbTextCompare) > 0 Then
        IsBhpServerResponse = True
    Else
        IsBhpServerResponse = False
    End If
End Function

Function IsCurrentApiVersion(text)
    If InStr(1, text, """apiVersion"":5", vbTextCompare) > 0 Then
        IsCurrentApiVersion = True
    Else
        IsCurrentApiVersion = False
    End If
End Function

Function ReadSmallTextFile(path)
    On Error Resume Next
    Dim stream, txt
    If Not fso.FileExists(path) Then
        ReadSmallTextFile = ""
        Exit Function
    End If
    Set stream = fso.OpenTextFile(path, 1, False)
    If Err.Number <> 0 Then
        Err.Clear
        ReadSmallTextFile = ""
        Exit Function
    End If
    txt = ""
    If Not stream.AtEndOfStream Then txt = stream.ReadAll()
    stream.Close
    ReadSmallTextFile = Trim(txt)
End Function

Function ProbeActiveServer(timeoutMs)
    Dim recordedPort, infoText
    recordedPort = ReadSmallTextFile(activeFilePath)
    If IsNumeric(recordedPort) Then
        infoText = HttpGetText("http://127.0.0.1:" & recordedPort & "/api/server-info", timeoutMs)
        If IsBhpServerResponse(infoText) Then
            ProbeActiveServer = infoText
            Exit Function
        End If
    End If
    infoText = HttpGetText("http://127.0.0.1:8765/api/server-info", timeoutMs)
    If IsBhpServerResponse(infoText) Then
        ProbeActiveServer = infoText
        Exit Function
    End If
    ProbeActiveServer = ""
End Function

Function ResolveBrowserTarget(infoJson)
    Dim localUrl
    localUrl = ExtractJsonStringField(infoJson, "localUrl")
    If Len(localUrl) = 0 Then localUrl = "http://localhost:8765"
    ResolveBrowserTarget = localUrl & "/"
End Function

Sub OpenUrl(targetUrl)
    shell.Run """" & targetUrl & """", 1, False
End Sub

Dim existingInfo
existingInfo = ProbeActiveServer(350)
If IsBhpServerResponse(existingInfo) Then
    If IsCurrentApiVersion(existingInfo) Then
        OpenUrl ResolveBrowserTarget(existingInfo)
        WScript.Quit 0
    Else
        Dim stopScriptPath, stopWinDir, stopPsExe
        stopScriptPath = fso.BuildPath(folder, "end-bhp.ps1")
        If fso.FileExists(stopScriptPath) Then
            stopWinDir = shell.ExpandEnvironmentStrings("%SystemRoot%")
            stopPsExe = fso.BuildPath(stopWinDir, "System32\WindowsPowerShell\v1.0\powershell.exe")
            If Not fso.FileExists(stopPsExe) Then stopPsExe = "powershell.exe"
            shell.Run """" & stopPsExe & """ -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File """ & stopScriptPath & """", 0, True
            WScript.Sleep 400
        End If
    End If
End If

If Not fso.FileExists(serverPath) Then
    MsgBox "File bootstrap\server.ps1 tidak ditemukan di folder:" & vbCrLf & folder, vbCritical, "Pengendalian Barang Habis Pakai"
    WScript.Quit 1
End If

On Error Resume Next
If fso.FileExists(errorLogPath) Then fso.DeleteFile errorLogPath, True
If fso.FileExists(activeFilePath) Then fso.DeleteFile activeFilePath, True
Err.Clear
On Error GoTo 0

Dim winDir, psExe, launchCmd
winDir = shell.ExpandEnvironmentStrings("%SystemRoot%")
psExe = fso.BuildPath(winDir, "System32\WindowsPowerShell\v1.0\powershell.exe")
If Not fso.FileExists(psExe) Then psExe = "powershell.exe"

launchCmd = """" & psExe & """ -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File """ & serverPath & """ -NoBrowser"
shell.Run launchCmd, 0, False

Dim attempt, infoResp, errText
For attempt = 1 To 40
    WScript.Sleep 200
    errText = ReadSmallTextFile(errorLogPath)
    If Len(errText) > 0 Then
        MsgBox "Server gagal dijalankan:" & vbCrLf & vbCrLf & errText, vbCritical, "Pengendalian Barang Habis Pakai"
        WScript.Quit 1
    End If
    infoResp = ProbeActiveServer(350)
    If IsBhpServerResponse(infoResp) Then
        OpenUrl ResolveBrowserTarget(infoResp)
        WScript.Quit 0
    End If
Next

errText = ReadSmallTextFile(errorLogPath)
If Len(errText) > 0 Then
    MsgBox "Server gagal dijalankan:" & vbCrLf & vbCrLf & errText, vbCritical, "Pengendalian Barang Habis Pakai"
Else
    MsgBox "Server Pengendalian Barang Habis Pakai belum merespons." & vbCrLf & _
           "Pastikan PowerShell diizinkan berjalan, atau jalankan .\artisan.ps1 serve untuk melihat detail.", vbExclamation, "Pengendalian Barang Habis Pakai"
End If
WScript.Quit 1
