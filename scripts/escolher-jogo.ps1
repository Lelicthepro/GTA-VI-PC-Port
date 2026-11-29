# Opens Windows' own "Open" window so the player picks the game's executable (Game.exe or game_scarlett_master.exe)
# from their own dump, and prints the path chosen (nothing if they cancel). Used by Jogar-VIctory-Poors.cmd.
Add-Type -AssemblyName System.Windows.Forms
$dialog = New-Object System.Windows.Forms.OpenFileDialog
$dialog.Title = 'VIctory Poor''s Edition: escolha o Game.exe (ou game_scarlett_master.exe) do SEU dump do GTA VI'
$dialog.Filter = 'Executavel do jogo|*.exe'
$dialog.CheckFileExists = $true
$dialog.Multiselect = $false
if ($dialog.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
    $dialog.FileName
}
