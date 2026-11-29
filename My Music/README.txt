MY MUSIC - songs for RetroCRT's Windows Media Player
====================================================

Put your own MP3 or OGG (Vorbis) files in this folder, then list them in
..\WMPLibrary.lua (open it with Notepad; the "MY MUSIC" list is at the bottom):

    { title = "One More Time", artist = "Daft Punk", album = "Discovery", genre = "House", file = "daft_punk_one_more_time.mp3", length = 320 },

  file   = the file name in this folder
  length = song length in seconds (optional, shown in the playlist)
  bpm    = tempo (optional, the visualizations pulse at it)

Then RESTART World of Warcraft completely. The game only sees files that existed
when it started, and an add-on can't look inside folders, so every song has to be
listed in WMPLibrary.lua. (Changing only the list needs just a /reload.)

Tips
  * Short, simple file names without accents work best: song_name.mp3
  * Songs play on the game's Music channel: the in-game Music volume (and the WMP
    volume slider, which moves it) controls them. If Music is turned off in the game's
    sound options, songs play on the Master channel instead.
  * A missing file just shows "Windows Media Player cannot play the file" and skips.

Why no Spotify / internet radio? WoW add-ons have no network access and can't hear
other programs, so WMP can only play the game's own soundtrack and files in here.
