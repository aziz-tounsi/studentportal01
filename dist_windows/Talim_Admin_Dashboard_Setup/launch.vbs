Set fso = CreateObject("Scripting.FileSystemObject")
Set shell = CreateObject("WScript.Shell")
appDir = fso.GetParentFolderName(WScript.ScriptFullName)
urlFile = appDir & "\app_url.txt"
targetUrl = "http://127.0.0.1:58411"

If fso.FileExists(urlFile) Then
  Set tf = fso.OpenTextFile(urlFile, 1)
  If Not tf.AtEndOfStream Then
    customUrl = Trim(tf.ReadLine())
    If Left(LCase(customUrl), 4) = "http" Then
      targetUrl = customUrl
    End If
  End If
  tf.Close
End If

If Left(LCase(targetUrl), 16) = "http://127.0.0.1" Then
  psCmd = "powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File """ & appDir & "\server.ps1"" -Port 58411"
  shell.Run psCmd, 0, False
  On Error Resume Next
  Set http = CreateObject("WinHttp.WinHttpRequest.5.1")
  For i = 1 To 25
    WScript.Sleep 150
    Err.Clear
    http.Open "GET", "http://127.0.0.1:58411/version.json", False
    http.SetTimeouts 200, 200, 200, 200
    http.Send
    If Err.Number = 0 And http.Status = 200 Then Exit For
  Next
  On Error GoTo 0
End If

profileDir = shell.ExpandEnvironmentStrings("%LOCALAPPDATA%") & "\PythaOne\AdminDashboard\profile"
If Not fso.FolderExists(shell.ExpandEnvironmentStrings("%LOCALAPPDATA%") & "\PythaOne") Then
  fso.CreateFolder(shell.ExpandEnvironmentStrings("%LOCALAPPDATA%") & "\PythaOne")
End If
If Not fso.FolderExists(shell.ExpandEnvironmentStrings("%LOCALAPPDATA%") & "\PythaOne\AdminDashboard") Then
  fso.CreateFolder(shell.ExpandEnvironmentStrings("%LOCALAPPDATA%") & "\PythaOne\AdminDashboard")
End If

chrome1 = shell.ExpandEnvironmentStrings("%ProgramFiles%") & "\Google\Chrome\Application\chrome.exe"
chrome2 = shell.ExpandEnvironmentStrings("%ProgramFiles(x86)%") & "\Google\Chrome\Application\chrome.exe"
chrome3 = shell.ExpandEnvironmentStrings("%LocalAppData%") & "\Google\Chrome\Application\chrome.exe"
edge1 = shell.ExpandEnvironmentStrings("%ProgramFiles(x86)%") & "\Microsoft\Edge\Application\msedge.exe"
edge2 = shell.ExpandEnvironmentStrings("%ProgramFiles%") & "\Microsoft\Edge\Application\msedge.exe"

browserExe = ""
If fso.FileExists(chrome1) Then
  browserExe = chrome1
ElseIf fso.FileExists(chrome2) Then
  browserExe = chrome2
ElseIf fso.FileExists(chrome3) Then
  browserExe = chrome3
ElseIf fso.FileExists(edge1) Then
  browserExe = edge1
ElseIf fso.FileExists(edge2) Then
  browserExe = edge2
End If

If browserExe = "" Then
  shell.Run targetUrl, 1, False
Else
  cmd = """" & browserExe & """ --app=""" & targetUrl & """ --user-data-dir=""" & profileDir & """ --no-first-run --no-default-browser-check"
  shell.Run cmd, 1, False
End If