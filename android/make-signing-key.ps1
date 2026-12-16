# Creates the key that signs Chore Board for Android, on your own PC.
# It never leaves your computer except when you paste it into GitHub's secrets.
$ErrorActionPreference = "Stop"
$folder = Join-Path ([Environment]::GetFolderPath("MyDocuments")) "ChoreBoard signing key"
$file = Join-Path $folder "choreboard-android.pfx"
$note = Join-Path $folder "password.txt"
if (Test-Path $file) { throw "You already have a key in '$folder'. Keep using it: a new key can't update apps signed with the old one." }

New-Item -ItemType Directory -Force $folder | Out-Null
$password = ([guid]::NewGuid().ToString("N") + [guid]::NewGuid().ToString("N")).Substring(0, 40)
$cert = New-SelfSignedCertificate -Type Custom -Subject "CN=Chore Board" -KeyAlgorithm RSA -KeyLength 3072 `
    -KeyExportPolicy Exportable -KeyUsage DigitalSignature -CertStoreLocation Cert:\CurrentUser\My -NotAfter (Get-Date).AddYears(30)
Export-PfxCertificate -Cert $cert -FilePath $file -Password (ConvertTo-SecureString $password -AsPlainText -Force) | Out-Null
Remove-Item "Cert:\CurrentUser\My\$($cert.Thumbprint)"
Set-Content -Path $note -Value $password -NoNewline

Write-Host "Key saved in '$folder'. Back up that folder: without it you can't update the app." -ForegroundColor Green
if (-not $env:CI) {
    Set-Clipboard ([Convert]::ToBase64String([IO.File]::ReadAllBytes($file)))
    Read-Host "Copied. On GitHub, add a secret named ANDROID_KEY and paste. Then press Enter here"
    Set-Clipboard $password
    Read-Host "Copied. Add a secret named ANDROID_KEY_PASSWORD and paste. Then press Enter here"
    Set-Clipboard " "
    Write-Host "Done." -ForegroundColor Green
}
