Feature: The player starts the network editor alone and saves into the savegame
  The AutoDrive network editor is the drive-lab web page ("Netz bearbeiten", 2026-12-10). Decided by the user (2026-12-18): it
  stays a web page, there is no in-game mod. Up to now it needs Claude to start its server, and it saves only into
  drive-lab/networks. Now it gets a desktop icon that starts it, and it saves straight into the savegame with a backup.
  The Lotse needs no change: it reads AutoDrive's network in the game after the savegame is loaded, so it drives on the new
  roads after the next game start.
  The tests are Pester tests of drive-lab/tools (named "Pester: <Describe>" or "Pester: <Describe> / <It>"). The page itself
  (save button, warning, backup list, the editor alone) was checked by hand in the browser on 2026-12-18, with a copy of
  savegame3; the page calls /alive every 30 s while it is open.

  Rule: Starting with the desktop icon (decided 2026-12-18)

    Scenario: A double-click opens the editor  [Pester: Start-NetworkEditor.ps1]
      Given the icon "AutoDrive-Netz-Editor" is on the desktop
      When the player double-clicks it
      Then their browser opens the editor
      And no other window opens (the server runs hidden)

    Scenario: A second double-click starts no second server  [Pester: Start-NetworkEditor.ps1]
      Given the editor is already running
      When the player double-clicks the icon again
      Then their browser opens the editor once more
      And the editor still runs only once

    Scenario: It stops by itself after the page is closed  [Pester: serve.ps1 with -IdleStop, Pester: Test-IdleTimeout]
      Given the editor is running
      When the player closes every tab of the editor
      Then the hidden server stops by itself within 3 minutes
      But it does not stop while a tab of the editor is open, even in the background or a minimised browser

    Scenario: Something it needs is missing  [Pester: Start-NetworkEditor.ps1 without LuaJIT]
      Given LuaJIT is not installed
      When the player double-clicks the icon
      Then a message box says in German what is missing and how to install it

    Scenario: Putting the icon on the desktop  [Pester: Install-NetworkEditor.ps1]
      When the install step runs once
      Then the icon is on the desktop, with its own picture
      And nothing else on the computer is changed

  Rule: Saving into the savegame (decided 2026-12-18)

    Scenario: Saving puts the edited network into the savegame, with a backup first  [Pester: Save-IntoSavegame / writes the edited network into the savegame after a backup of the old one]
      Given the player edited the network of savegame3
      And FS25 is closed
      When they click "In den Spielstand speichern"
      Then a backup of savegame3's AutoDrive_config.xml is made first
      And then the edited network is written into savegame3's AutoDrive_config.xml
      And AutoDrive's settings in that file stay as they were
      And the page says which savegame was saved and where the backup is

    Scenario: Not while FS25 runs  [Pester: Save-IntoSavegame / writes nothing while FS25 runs, Pester: Test-GameRunning]
      Given FS25 is running
      When the player clicks "In den Spielstand speichern"
      Then nothing is written
      And the page says to close FS25 first, because AutoDrive would overwrite the edits on its next save
      And the edits stay in the page, so they can be saved after closing FS25

  Rule: When the savegame changed meanwhile, and backups (decided 2026-12-18)

    Scenario: The game saved the savegame while the player was editing  [Pester: Save-IntoSavegame / asks first when the game saved the savegame meanwhile and saves when told to]
      Given the player opened savegame3 in the editor
      And afterwards the game saved savegame3, so its AutoDrive network changed
      When they click "In den Spielstand speichern"
      Then nothing is written yet
      And the page says that the savegame changed since it was opened, and that saving would lose those changes
      And the player chooses "trotzdem speichern" or "abbrechen"

    Scenario: Getting a backup back  [Pester: Restore-Backup, Pester: New-Backup, Pester: Get-BackupList]
      Given there are backups of savegame3
      And FS25 is closed
      When the player picks one in the list "Sicherungen" and clicks "zurückholen"
      Then that backup is savegame3's AutoDrive_config.xml again (and the file it replaces gets a backup too)
      And the last 10 backups of each savegame are kept, older ones are removed
