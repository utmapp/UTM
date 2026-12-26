UTM Clipboard for Mac OS 9
==========================

Shares text between the Mac and Mac OS 9 (copy on one side, paste on the other).

Install
1. Drag "UTM Clipboard" onto the System Folder (the Finder puts it in Extensions).
2. In UTM, turn on Clipboard Sharing for the VM (Settings > Sharing).
3. Restart Mac OS 9.

Notes
- Text only. Mac OS 9 text is MacRoman: accented letters and common symbols
  are converted, characters MacRoman lacks (emoji, many symbols) become "?".
- Text from the Mac goes to Mac OS 9 while UTM is the active application.
- Applications that keep their own copy of the clipboard (TextEdit-based ones)
  may need to be switched away from and back before pasting new Mac text.
- Needs UTM's Mac OS 9 drivers (the .VirtioSerial driver UTM loads at boot).
