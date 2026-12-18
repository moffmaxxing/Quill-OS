QUILL OS
========
An operating system written in Quill in the style of a simple 1990s command-line OS: boot screen, accounts and login, a command line,
full-screen apps, a virtual disk with its own file system, and apps you can install after the fact.

VERSION HISTORY (newest first)
=============================

NEW IN 5.4
  * BUSY tag: when an app keeps Quill OS waiting for more than half a second (a slow program, a heavy
    scene), a yellow "BUSY 1.2s" tag with a small spinner appears at the right end of the top bar and
    counts up while the app works. It disappears by itself as soon as the app answers.
  * SYSTEM IS BUSY box: after 1.5 s the whole screen turns into a blue "System is busy" box (like the
    old Windows 9x one). Esc ends the stuck program and returns to Quill OS; any other key keeps waiting
    (a fresh 10 s). With no key at all the program is stopped by itself after 10 s. Your files are safe:
    only that program is stopped, the disk is saved, and Task Manager shows it as 'stopped'.
  * SLOW SYSTEM JOBS: backing up, restoring, wiping an account and wiping the disk show a small labelled
    "System is busy" box with the step it is on ("Locking the backup with the password" ...) and a
    progress bar once they take longer than half a second. They can not be cancelled (stopping half-way
    could damage data) and the app that asked is not stopped for taking long.
  * Both are drawn from inside the running program (the interpreter checks in every ~2000 statements),
    so they appear even while the app is stuck. Waiting in the file picker does not count as busy.
  * Limit: one single long built-in call (for example a huge file operation) cannot show anything until it
    returns, because nothing is running in between; the old 3 s safety stop still covers that case.
  * TEST COMMAND:  test busy [app|system] [seconds] [backup]
        test busy             pretend the Terminal itself hangs for 12 s
        test busy 30          ... for 30 s (2 to 120)
        test busy chess       pretend another open app hangs (name, or #pid; type ps to list them)
        test busy system      pretend a SYSTEM job (the small box with a progress bar)
        test busy ... backup  also save the disk when the test ends
    A test uses the real tag and boxes (labelled TEST). Esc or the deadline only end the pretend hang -
    no app is stopped, and NOTHING is saved unless you add the word backup.
    The Terminal prints how the test ended. test busy help  shows this list.
  * FULLSCREEN: type  fullscreen  to put Quill OS into real console fullscreen (like Alt+Enter), window  to go back to a
    normal window, and  window max  for a maximized window. F11 toggles fullscreen / window. The Terminal says the new size
    (for example 240 columns x 63 rows) and everything redraws to fit. The choice is remembered for the next start.
    Short forms: FS = fullscreen, Win = window (Win max too). Typing  screen  on its own lists the options, including
    screen fit  (tidy the window) and  screen debug  (facts for bug reports).
    It works in the window Quill OS opens for itself (QuillOS.exe or launch.bat). A copy running inside Windows Terminal
    can not be resized by Quill OS: the command says so, and Windows Terminal's own F11 does the job there.
    (Found with screenprobe.py: the old borderless method does not work on a console window, real fullscreen does.)
    The console's scrollback buffer is cut down to the window size after every mode change, so there are no scrollbars.
    If you drag the window edge and scrollbars come back, type  screen fit  (or run  window  again) to tidy it.
    screen debug  prints facts about the console window for bug reports.
  * BACKUPS command: Backups now lists the newest backup files in /backups first, with date, size and
    name. Backups 25 shows 25, Backups all shows every one, Backups bob shows one account's.
  * TERMINAL TEXT SELECTION: drag with the mouse to highlight text in the Terminal (the drag can go up
    or down past the edge to scroll), then press Ctrl+C to copy it to the clipboard. Any other key drops
    the highlight. A plain click on a listed name still opens it. With nothing highlighted Ctrl+C
    cancels the line as before.

NEW IN 5.3
----------
  - COMPILER (type  comp;  in the Editor press ALT C on a .q program): modelled after the TempleOS compiler. It prints the
    passes (reading, parsing, checking, optimizing, writing), then every problem with its line and the line of code, and Enter
    takes you to the problem in the Editor. F6 is COMPILE CHECK: it finds the mistakes and runs nothing and writes nothing.
    F5 compiles and runs (a program with a draw function starts as an app), F7 writes a .qc file to
    Documents\Quill\Compiled on your computer, F8 shows the stack-code listing.  In the Terminal:  comp [file]  and
    comp check <file>  (prints the result in the Terminal).
  - The Editor's ALT C now opens the Compiler; turning spell check on or off in .txt files moved to ALT S.
  - Help, Apps and Shortcuts are now split into sections with headings (type  help files,  apps games,  shortcuts editor  to see
    just one section).  Apps are grouped: SYSTEM, WRITE & PROGRAM, CREATE, MEDIA, TOOLS, GAMES, and your installed apps.
    An app puts itself in a section with a  # group:  line at the top.
  - HEX COLOR (type  hexcolor) is now built in, in the TOOLS section: RGB sliders, hex / rgb() codes to copy, all 148 CSS colour names.
  - Shortcuts now also lists the Website Developer, Sprite Editor, Model Editor, Model Viewer and Hex Color (type  shortcuts sprite).
  - TETRIS is no longer built in. It is supplied as a separate file, tetris.q: type  Install  and pick it to add it back.

NEW IN 5.2
----------
  - PHYSICS LAB (type  physics  or  phys [scene];  Files: Enter on a .qph scene): a 2D physics sandbox. Build a scene with the
    Circle / Box / Triangle / Ground tools (click for a standard size, drag to choose the size) and the Hinge / Rod / Rope /
    Spring joint tools, press Space to run it, and grab bodies with the mouse. Enter edits a body's size, position, speed,
    density, friction, bounce and colour; F2 sets gravity; Del removes, D copies, Ctrl+Z / Ctrl+Y undo and redo, [ ] change
    the speed, V shows speed arrows, C contact points, F fits the view, Space pauses, R puts everything back as saved.
    Scenes are .qph text files (saved to /home/<you>/physics). Ten built-in scenes: bouncing_balls pendulums newtons_cradle
    dominoes tower seesaw car rope_bridge springs plinko.  The format is described in PHYSICS_FORMAT.txt.
  - Programs:  phys_parse  phys_serialize  phys_world  phys_step  phys_draw ...  (see APP_GUIDE.txt).

NEW IN 5.1
----------
  - MUSIC COMPOSER (type  composer  or  compose;  Files: Enter on a .qav song;  Jukebox: E):  makes songs, modelled after
    the "Psalmody" song maker. A staff shows the notes (the length under each note, the words under that), with piano tiles
    below, a tempo slider, and the note-length buttons. Type A to G for notes (1-6 pick the length, . dotted, T triplet,
    Z / X octave, Space a rest), or click the piano tiles or the staff. Up / Down change the last note a semitone, [ ] change its
    length, W types the words under the notes, F2 sets the title / artist / tempo / meter / voice / volume / loop, Enter plays,
    P plays from the cursor, Ctrl+Z / Ctrl+Y undo and redo, Ctrl+S saves (to /home/<you>/songs). It asks to save before you leave.
  - The Quill Music format (.qav) is now written by the Composer: the Text Editor no longer creates or saves .qav files (no .qav
    type in its Save box, no F5 / ALT K / ALT I / colours for songs; saving to a .qav name is refused). Opening a song from the
    Jukebox (E) or Files (Enter) goes to the Composer. QAV_FORMAT.txt describes what the Composer writes and keeps.
  - Text Editor, Files, Model Editor, Model Viewer: the bottom line now shows the file name (Files: the folder), then a line ( | ), then notices in a small highlighted box.
  - Programs:  compose_text(song)  compose_load(text)  compose_note(midi, beats, tempo, wave, volume)  (see APP_GUIDE.txt).

NEW IN 5.0
----------
The Kernel console's Auto Complete is now a box on the right-hand side of the screen, like the
Terminal's. Type part of a command and it lists what fits; Tab opens it, Up/Down and Enter pick
one (it is typed, not run), Esc closes it.

NEW IN 4.9
  - LOCK THE SESSION: type  lock,  press F10, or choose Lock in the Ctrl+Q power menu. Everything is hidden behind a password box and your
    apps stay open exactly as they were; only your own password brings them back. Wrong passwords make you wait (2 s, then longer).
    Esc on the lock screen offers to log out instead (unsaved work is lost). An account with no password cannot be locked (set one with passwd).
  - AUTO LOCK: if nothing is typed or clicked for 5 minutes while you are signed in, the session locks by itself.
    lock timeout <minutes>  changes it for your account (1 - 1440),  lock timeout off  turns it off,  lock timeout  shows it.
  - Model Editor: the command box (and every other one-line box in it) now has the same outlined frame as the Save box.
  - KERNEL CONSOLE AUTO COMPLETE: press Tab to finish a command (disk check / backup / restore, ls folder names, frame numbers,
    addresses); press Tab twice to list the choices. The grey text after what you type is a suggestion (from your history, or the
    first command that fits): Tab or Right accepts it.

NEW IN 4.8
  - Model Editor: quitting (Esc, F12 or the Exit button) now asks "Save the changes?" (Save / Don't save / Cancel) for a model with changes
    or one that has never been saved.
  - Model Viewer: Esc while viewing a model goes back to the model list; Esc again quits.
  - Task Manager keyboard shortcuts: Del / E / K end the task, S cycles the sort column, P N T C A sort by PID / Name / State / CPU / Age
    (press again to reverse), R reverses the order, Home End PgUp PgDn move, F5 refreshes, F1 lists the keys, Q or Esc quits.
    Clicking a column heading sorts by it too.

NEW IN 4.7  -  3D MODELS
  - New file type .qm3: plain-text 3D models (points, flat-coloured faces, lines, parts that move, animations).
    The kernel draws them with its own renderer, solid / wire / both, in the same half-block characters as sprites.
    Full description: QM3_FORMAT.txt.   Example program: examples/model_demo.q.
  - Model Viewer (type  model <name>):  arrows or the mouse turn it, + - zoom, M drawing mode, A / Space animations, E edits it.
  - Model Editor (type  model new  or  model edit <name>):  points, faces, lines, parts, colours and animation lists with a live
    preview.  Click points to choose them, Space picks points in order, F makes a face, L a line.  The : command line has
    scale / move / rotate / mirror / center / snap and  add / new  for cube, pyramid, prism, cylinder, cone, sphere, plane,
    diamond and torus.  Undo / redo, the same Save box as the Text Editor.
  - Eight built-in models: cube, gem, house, planet, robot (walks), rocket, tree, windmill.
  - Terminal:  model import <file.obj>  turns a Wavefront .obj into a .qm3.     Files: Enter on a .qm3 opens the viewer.
  - Text Editor: .qm3 files get colours, Auto Complete, ALT I phrases, ALT K checking and F5 (opens the Model Editor).
  - For programs: model_text, model_draw, model_add, model_change, model_serialize ... (see QM3_FORMAT.txt).

NEW IN 4.6  -  The Quill OS icon is now put directly on the close-warning box when it opens.

NEW IN 4.5  -  The Quill OS icon now also appears on the close-warning box (it is set as the window's class icon as well as its title-bar and taskbar icon).

NEW IN 4.4
  - Sprite Editor: the Save box and the "Unsaved changes" box are now the same as the File Editor's (outlined box, Folder / File name / File type, Save / Don't save / Cancel).
  - File Explorer: Esc, Q, F12 and the Exit button now ask "Close the File Explorer?" first (Close / Stay).
  - Clicking the X on the Quill OS window no longer closes it by itself. The X is greyed out so Windows cannot close the window; clicking it shows a Yes / No box saying system data could be lost and advising you to save, close all applications and shut down with the built-in commands (shutdown in the Terminal, or the Power menu). Only Yes closes Quill OS (the disk is saved and it shuts down normally); No carries on. Closing from the taskbar menu or Task Manager cannot be refused by any program, so there the disk is saved and a warning shown.

NEW IN 4.3  -  Files app: Ctrl+V now pastes (and Ctrl+C / Ctrl+X copy / cut), as well as V / C / X. Pasting never fails on a name clash: copies get copy1_of_, copy2_of_...

NEW IN 4.2  -  System can back up and restore every account (with that account's password), not just itself.

NEW IN 4.1  -  WIPING AND BACKING UP ACCOUNT DATA
--------------------------------------------------
Terminal commands (type  backup help):
  backup [user] [file]       saves an account's files (its /home folder) in a LOCKED file - /backups/<user>-<date>.qbk, or the
                             file you name (for example a USB drive:  backup bob /usb/E/bob.qbk).  The backup is encrypted
                             with that account's password (the account must have one), so it can not be opened, listed or
                             restored without it.
  restore <file> [user]      replaces that account's files with the backup.  Asks for the password the account had when
                             the backup was made (Enter = the current password).  Backups list:  backups
  wipe [user]                deletes all files of an account (it stays, with its password).  Asks you to type YES.
  wipedisk                   System only: erases the WHOLE disk (all accounts, files, settings, backups on it) and starts
                             Quill OS again like a new computer.  You must type  WIPE DISK  and the System password.
Who may do what (the kernel checks it; you always type your own password first):
                    wipe files            back up / restore
  standard user     own account           own account
  administrator     own + standard users  own + standard users
  System            itself (a reset) and  any account
                    any other account
A backup of another account also needs THAT account's password.  System can never be deleted, only reset.
Backups on the disk are encrypted but not hidden: copy them to a USB drive if you want a safe copy (a disk wipe erases
/backups too).  A wipe overwrites the old disk file with zeros; SSDs and Windows' own backups may still keep older copies.
For programs:  data_check(action, user)  data_backup(user, yourPw, userPw, [file])  data_restore(file, user, yourPw,
backupPw)  data_wipe(user, yourPw)  disk_wipe(systemPw, "WIPE DISK")  - each returns {"ok": ..., "error": ...}.

NEW IN 4.0  -  BOOTING FROM THE INSTALLER
-------------------------------------------
* The Desktop / Start Menu shortcut is gone (install_shortcuts.bat was removed). Boot Quill OS from the Quill OS Installer.
* When Quill OS boots, a window asks where to boot to. A drop-down box offers Terminal or Kernel; press Confirm.
  Terminal = the normal start (log in, apps, Terminal).  Kernel = the kernel console without starting the system.
  Cancel cancels booting and closes Quill OS.
* For scripts: quillos.py --boot terminal | --boot kernel (or QUILLOS_BOOT=...) skips the window.  If no window can be
  opened (tkinter missing) Quill OS boots to the Terminal.

NEW IN 3.9  -  SPRITE SHAPES, AND .QSP FILES IN THE EDITOR
--------------------------------------------------------
* Vector shapes in sprites: dot, line, rect, box, circle, disc, poly and fill lines after a frame's rows (or in a
  'vector' frame with no rows). New built-in sprite: sun (shapes only). See QSP_FORMAT.txt.
* Sprite Editor: L line, B rectangle, J circle, G outline/filled, Q remove the last shape, K turn shapes into pixels.
* The text Editor knows .qsp: colours (pixel rows as colour blocks), Auto Complete, ALT I Insert, ALT K check,
  F5 opens the Sprite Editor.

NEW IN 3.8  -  SPRITES AND THE SPRITE EDITOR
-------------------------------------------
* .qsp sprites: small pictures in a plain-text format with frames, a palette and named animations.
  Full description: QSP_FORMAT.txt.
* Sprite Editor (new app): pencil, eraser, fill, picker, mirror, colours, frames, onion skin, live animation
  preview, undo/redo, resize. Terminal:  sprite new  or  sprite hero.  In Files, Enter on a .qsp opens it.
* For programs: sprite_text, sprite_draw, sprite_hit, sprite_lib ... (see QSP_FORMAT.txt, examples/sprite_demo.q).
* Four built-in sprites: ball, heart, hero, star.

NEW IN 3.7  -  ERROR MESSAGES, ERROR TEST, CLEANER TERMINAL TEXT
-------------------------------------------------------------
* The grey description after each app name is gone (apps, Installer): only the icon, name and version stay.
* Terminal text now wraps at spaces, not in the middle of words. Continuation lines keep the indent (or the
  column of a  name   text  listing), and everything re-wraps when the window is resized.
* New friendly messages: corrupted (garbled) files, binary files, encrypted files (PGP, age, OpenSSL),
  BitLocker drives, damaged / password-protected zips, damaged disk, disk full, too large, permission denied,
  read-only, not found, name taken, folder not empty, bad name, USB removed, file in use.
  Opening a file that is really corrupted, binary or encrypted (cat, the Editor, Files, USB) now says which.
* TEST ERROR:  test error  lists the messages;  test error <name>  shows one;  test error all  shows all.
  (also  testerror <name>).  Corrupted / binary / encrypted / bitlocker / zippass run the real file check on
  a sample first and tell you if it was recognised.

NEW IN 3.6  -  .QAV SONGS, THE JUKEBOX AND A MUSIC-AWARE EDITOR
---------------------------------------------------------------
QAV (Quill Audio Video) is a new text file format for songs: ONE voice (one note at a time, like the old PC speaker),
with lyrics that follow the notes and little text pictures that change as the song goes on.  Files end in .qav.
The whole format is described in QAV_FORMAT.txt; the shortest song looks like this:

    title: Three Notes
    tempo: 120
    o4 q C D E | h G |
    lyrics: Do re mi sol

* MUSIC COMPOSER  (type  composer  or  compose;  Files: Enter on a .qav; Jukebox: E):
    - songs are written here, not in the Editor: type the notes (A-G), click the staff or the piano tiles, set the
      tempo with the slider, add words under the notes (W), then Enter plays.  See QAV_FORMAT.txt for all the keys.
    - the Editor can still show a .qav file but no longer saves one.
* JUKEBOX  (Start menu, or type  jukebox ; in Files select a .qav and press P):
    - the built-in songs (key 1) and your songs in /home/<you>/songs (key 2); Enter plays, Space pauses, Left / Right jump
      5 seconds, [ ] change the speed, L loops, A goes on to the next song by itself, N / P next and previous.
    - the words are shown with the syllable being sung lit up; the song's own pictures appear in the middle (a keyboard that
      lights each note is shown when a song has no scenes).  Click the progress bar to jump.
    - E opens the song in the Music Composer.  A built-in song is copied to your songs folder first, so you can change it.
    - songs keep playing when you leave the Jukebox (Esc); Terminal:  play stop.
* TERMINAL:  play ode_to_joy | play ~/songs/mine.qav | play o4 q E E F G | play stop | pause | resume
* PROGRAMS:  play("o4 q E E F G") plays notes in the background; qav_play(), qav_state() and friends play whole songs
  (see APP_GUIDE.txt).
* FIVE BUILT-IN SONGS:  ode_to_joy, twinkle, happy_birthday, frere_jacques and quill_theme - a guided tour of the format,
  with three scenes, sections, a repeat, a tempo change, a transposed repeat and lyrics.  Open it in the Editor and press F5.
* Songs are rendered to sound by Quill OS itself (no extra packages) and played through the same sound system as the
  system sounds, so Volume / Mute apply.  On Windows they play through the standard media interface; elsewhere the sound
  is silent but the pictures, words and timing still run.

NEW IN 3.5  -  PAINT
--------------------
A new app, Paint (Start menu, or type  Paint  in the terminal).  Draw with the mouse (click and drag) or the keyboard.
* CANVAS:  File > New canvas (CTRL N) - 16 x 16 up to 256 x 256 presets, or any size you type (largest 512 x 512), white or
  transparent.  Image > Canvas size changes it later; Image > Stretch scales the picture.
* TOOLS:  P pencil, E eraser (makes see-through pixels), F fill, S spray, L line, R rectangle, O ellipse (V fills shapes),
  K colour picker.  [ and ] change the brush size (1-16).  Esc cancels a shape while you are drawing it.
* COLOURS:  a 32-colour palette, and H to type or paste ANY hex colour (#ff8800, ff8800, #f80, "255 136 0", "transparent").
  There is a Draw and a Back colour (X swaps them; B makes the palette change the Back colour; or start the hex with "bg ").
  Recently typed colours are kept in the Custom row.
* IMAGE:  flip, rotate 90, invert, clear, replace one colour everywhere.   EDIT:  CTRL Z / CTRL Y undo and redo.
* VIEW:  + and - zoom (1, 2, 4, 8, 16), G pixel grid, wheel / sideways wheel / CTRL Left-Right / PgUp-PgDn scroll.
  Zoom 2 and above draw exact pixels; zoom 1 is a small preview.
* KEYBOARD DRAWING:  arrow keys move a cross, Space puts the pen down / lifts it (for shapes: start point / end point).
* SAVE / OPEN:  CTRL S saves a .qpaint picture in /home/<you>/paintings.  CTRL O opens a .qpaint, or a real BMP / PNG file
  from your computer (File > Open from this computer lets you browse).
* EXPORT (real files on your computer, default folder Documents\Quill\Paint):
    BMP  24-bit bitmap; see-through pixels become the Back colour.
    ICO  a Windows / website icon with the sizes you choose (16, 32, 48, 256 ...).  Small sizes are 32-bit with transparency,
         256 is PNG-compressed.  Draw a 32 x 32 or 64 x 64 picture and export an ICO for your website favicon.
    PNG  keeps transparency.
* The mouse now reports dragging and button release to apps that ask for it (a line  # mouse: drag  at the top of the app).

NEW IN 3.4  (File Editor and Website Developer - they share one editor)
------------------------------------------------------------------------
* UNDO / REDO:  CTRL Z undoes, CTRL Y (or ALT Z) redoes - up to 100 steps, and the cursor goes back where it was.  Typing a
  word, deleting a run of letters, a paste, a line delete and so on are each one step.  Making a new change clears redo.
* SELECT:  CTRL A selects everything.  CTRL L selects the current line (press it again to add the next line), or click a
  line number to select that line.  A selection is highlighted and the status bar shows "Sel 3 lines" / "Sel 12 chars".
  While something is selected:  CTRL C copies it, CTRL X cuts it, Backspace / Delete / CTRL K remove it, and typing, Enter,
  Tab or CTRL V replace it (one undo step puts it back).  Arrow keys or Esc let go of the selection.
  (With nothing selected CTRL C / CTRL X still copy / cut the whole line, as before.)
* SIDEWAYS SCROLLING for long lines and paragraphs.  When any line is wider than the window a scroll bar appears at the bottom:
    - click  <  or  >  to move, click the bar to jump (smooth) or to turn a page (fixed)
    - CTRL Left / CTRL Right scroll the view without moving the text cursor
    - sideways mouse wheel or a two-finger touchpad swipe scrolls it too
  Two modes (ALT H, or click the "Smth"/"Fixd" label on the bar; remembered in /home/<you>/.editor_scroll):
    SMOOTH  moves a few columns at a time and follows the cursor one column at a time
    FIXED   moves in whole pages, so the picture stays still until the cursor reaches the edge, then jumps one page

NEW IN 3.3
----------
* The "Site" app is now called "Website Developer" (Start menu, or type  Website Developer  /  site  /  webdev  in the terminal).
* Insert menu (Alt+I) for HTML files: a new "Links" group with 27 kinds of link - same tab, new tab, named tab, this window,
  parent frame, whole window, page of my site, jump to a section, back to top, email (with subject), phone, SMS, download,
  PDF in a new tab, external (nofollow), sponsored, image links, button-style link, tooltip link, placeholder link, and a
  "make every link open in a new tab" tag.  Pictures have their own "Images" group.  Type to filter the list.
* KERNEL CONSOLE - a special terminal built into the program itself (a Python module inside QuillOS.exe).  It needs no /system
  files, no disk and no Quill code, so it opens even when the core system files can not be reached.
    - In the terminal type:  kernel         - On the blue KERNEL PANIC screen press:  Ctrl + K
    - From the command line:  QuillOS.exe --kernel   (the system is not started)
  It asks for the System password first (read straight from the disk image; if the password store is unreadable it opens anyway).
  Commands:  panic (type, message, cause, guilty function and the memory addresses of its code and frame), trace (whole call
  chain), frame <n> (variables with addresses), addr <0x...> (look inside an address), log, check (tests boot.q, every system
  app, the dictionaries and the program modules), disk check / backup / restore, mem, objects, info, ps, ls, sync,
  reboot, shutdown, exit (back to where you were), quit (after a panic).
  Quill OS runs inside Python, so there are no raw RAM addresses: the addresses shown are the real memory addresses of the
  Python objects involved (valid while the program is running).  The console can not run arbitrary code or edit memory.
* A panic is now saved (lastpanic.json beside the disk) so  kernel  can explain the last one after a restart.
* If the system can not even start (the disk or a core file fails while starting), the panic screen is shown with Ctrl+K available.

NEW IN 3.2 - WEBSITE AUTO COMPLETE, THE INSERT TOOL, PROGRESS WINDOW, DISK SIZE BOX
------------------------------------------------------------------------------------
HTML / CSS / JavaScript Auto Complete (Editor, files ending in .html .htm .css .js)
* The menu on the right works like the terminal's: Tab moves into it, Up/Down choose, Enter inserts, click works, Esc closes.
* Type  <  and the start of a tag name  ->  tags (<div> inserts <div></div> with the cursor inside; <a> and <img> come with
  their href / src ready).   Type  </  ->  closes the tag that is still open.
* Inside a tag, type the start of an attribute  ->  attributes that belong to that tag (class, id, href, src, alt ...).
* Inside the quotes of  type=  target=  rel=  loading= ...  -> the allowed values.  Inside  src=  or  href=  -> the files of
  your site and of your Images folder (easy picture links).
* Type  &  -> special characters (&copy; &nbsp; &euro; ...).
* At the start of a line, a few letters of a phrase name (html5, form, fetch, flex ...) offer ready-made code.
* In .css files: property names (col -> color, column-gap) and CSS phrases.  In .js files: JavaScript phrases.
* ALT Q  opens the suggestions for what is at the cursor (and moves into the menu).
Insert tool - ALT I  (website files)
* Pick a group (Page, Links & images, Text, Lists, Table, Form, Layout, Media, Code: JavaScript, Code: CSS, HTML tags,
  Special characters), type to filter, Enter picks, Esc goes back.  It asks for what the snippet needs one step at a time
  (leave a step blank to skip it) and puts the code at the cursor, indented to match.
* Pictures: Links & images > Image lists the files of your Images folder (Site app > S > I); type to filter, or type a
  path / web address.  It then asks for the picture description (alt text) and inserts the <img> tag.
* "Code: JavaScript" and "Code: CSS" insert ready-to-edit programming snippets (fetch, loops, event listeners, flex / grid ...).
* The dictionary (112 tags, 93 attributes, 52 special characters, 97 CSS properties, 70 phrases) is compressed in the read-only
  /system/dict/html.z and decompressed in memory the first time it is needed in a session.  To change it edit
  tools/make_htmldict.py and run it.
Publishing
* Publishing from the Website Developer app or the terminal (Publish [site]) shows the same progress window as other long tasks:
  a green bar, what it is doing, Esc cancels.  "Publish status" no longer exists.
Disk size changed from the Installer
* If the Installer changes the disk size while Quill OS is open, a box appears: "The Quill OS disk size has been changed ...
  the system must be restarted" with Restart now / Later.  It is a normal message, never a kernel panic.  (Installer 1.3 and
  newer.)  If the size cannot be used (smaller than the data stored) the box says so and nothing changes.

NEW IN 3.1 - BUILD AND PUBLISH A WEBSITE (the Site app)
-------------------------------------------------------
Type  Website Developer  (or open it from the Start menu; "site" and "webdev" also work).  Your websites live in /home/<you>/sites/<name>/ as ordinary folders.
* N       new site (creates index.html, style.css, script.js) or, inside a site, a new file (about.html, css/extra.css ...)
* Enter   edit the selected file in the Editor (CTRL S saves, Esc comes back to the Site app)
* P       preview: your site opens in your browser from a small server on this computer only (http://127.0.0.1:...)
* U       publish to Cloudflare Pages (runs in the background; progress bar and the final address are shown)
* X       copy the whole site to a folder on your computer (to upload anywhere else)
* D       delete the selected file (asks first)      * S  Cloudflare settings      * Esc  back / close
Terminal:  Publish [site]  publishes a site (the same progress window is shown).

One-time Cloudflare setup (S in the Site app):
 1. Account ID: Cloudflare dashboard > Workers & Pages - copy "Account ID" (32 letters/numbers).
 2. API token: dash.cloudflare.com > My Profile > API Tokens > Create Token > Create Custom Token >
    Permissions: Account / Cloudflare Pages / Edit.  Copy the token when it is shown (Ctrl+V pastes it into the Site app).
 3. The Cloudflare Pages project is created for you the first time, named after your site folder
    (lower case letters, numbers and dashes).  It appears at  <name>.pages.dev.  Add your own domain in the Cloudflare
    dashboard (Workers & Pages > your project > Custom domains).
Notes:
* Quill OS files hold text only (HTML, CSS, JavaScript, SVG, JSON ...).  For pictures and fonts set an "Images folder" in
  the settings: a normal folder on your computer whose files are added to the site every time you preview or publish.
  Use normal links such as  <img src='photos/me.jpg'>  (files in the images folder keep their folder names).
* The API token is saved in /home/<you>/.site_config on the virtual disk (not encrypted). Press C in the settings to remove it.
  Files and folders whose names start with a dot are never published.
* Publishing replaces the live site with what is in the folder (plus the images folder). It needs an internet connection.
* Publishing uses Cloudflare's "Direct Upload" web interface. It was tested here against a stand-in server, not Cloudflare itself.

NEW IN 3.0 - SPELLING IN THE EDITOR (.txt files only)
-----------------------------------------------------
* The Editor checks spelling in .txt files (and in a new, unsaved file). Other file types (.q, .md, .json ...) are not checked.
* Misspelled words are shown in the theme's warning colour. Only the words on screen are checked, and a word is only
  checked once you have finished typing it (moved off it or typed a space/punctuation), so typing is never interrupted.
* Auto Complete: while you type a word of 3+ letters a menu appears on the right, in the same style as the terminal's.
  Tab moves into it, Up/Down choose, Enter inserts the word (clicking a row works too), Esc closes it.
* ALT Q  suggestions for the word at the cursor (corrections for a misspelled word, with "+ Add to dictionary" as the last row).
* ALT D  adds the word at the cursor to your personal dictionary: /home/<you>/personal_dictionary.txt (one word per line,
         you can edit it like any text file). Names and Quill words then stop being flagged.
* ALT S  turns spell checking on or off (remembered).  ALT C opens a .q program in the Compiler.
* UK English is the default. Settings -> Spelling (key L) switches the Editor between UK and US English.
* The word list is compressed in the read-only /system folder (/system/dict/words.z), so it does not use the virtual disk. It is
  decompressed in memory the first time the Editor is opened in a session; it is never written back.
* The word list is built from the SCOWL-derived Hunspell US dictionary; UK spellings (colour, centre, analyse, travelled ...) are
  produced from it by rules (tools/make_wordlist.py), so a few rare UK spellings may be flagged. -ize spellings are accepted
  in both UK and US modes. Add words with ALT D. To rebuild with your own SCOWL/Hunspell files run:
      python tools/make_wordlist.py en_GB.dic en_GB.aff      (see the comments at the top of that file)
* Alt+letter keys work on Windows and in terminals that send Esc+letter.
* Spelling suggestions are a plain "closest words" list; there is no grammar checking.

NEW IN 2.9
-----------
  - Smoother scrolling in the Terminal: the wheel moves a line at a time (faster when you keep turning it), the view glides
    to its target, PgUp / PgDn move half a page, and it can no longer scroll past the top into an empty screen.
  - Every pop-up box (the login screen, password prompts, recovery key window ...) uses the current theme and the framed style.
  - TEST COMMANDS (type  test):
      test loadingbar           shows the progress window used for long tasks (6 seconds)
      test kernelpanic [kind]   crashes the system on purpose (administrators only, asks first).  Kinds: general, boot,
                                memory, disk, quill, python, stack.  The panic screen offers R (restart) or Q (quit).
      test chars                draws every character and font Quill OS uses and reports any that cannot be shown
      testsound <name>          plays a system sound: ok, error, warn, info, notify, boot, login, logout, shutdown, crash
  - REPAIRS:  resetchars  resets every character and font to its default and, for anything this computer still cannot show,
    uses a plain look-alike (+ - | # instead of box lines and blocks).   resetsound  restarts the sound system
    (it replaces  sound reset).  "reset" on its own never restarts anything - use  restart  or  reboot.

NEW IN 2.8
-----------
  - CTRL V now pastes from the real Windows clipboard (terminal, login screens, Editor, Files) - e.g. the recovery key.
  - EDITOR: the top bar reads CTRL S Save / CTRL O Open / CTRL P Save As / CTRL F Find / ESC Quit.  The file name and
    line / column moved to the bottom bar.  The first save of a new file opens a box to name it (folder, name, type).
    CTRL P = Save As: change the folder, file name and file type (Left/Right picks the type; the extension follows).
    CTRL W no longer quits (Esc does).  Leaving with unsaved changes (Esc, F12, the Exit button, CTRL N, CTRL O) asks
    whether to Save, Don't save or Cancel.
  - FILES: press F (or / or CTRL F) to Find.  Matching files and folders (here and below) are listed as you type;
    Tab moves into the list, Up/Down choose, Enter or a click opens it (Enter in the box opens the first match).

NEW IN 2.7
-----------
  - New commands: Memory, Cpu (detail on the computer's memory / processor), Date (weekday, date, month, year),
    and  Fps <5-240>  /  Fps off  to cap how often the screen is redrawn (lower = less CPU).
  - Passwords are asked for hidden, twice:  Passwd [user]  and  AddUser <name>  prompt for them (no password on the
    command line any more).  The System password also asks for the recovery key.
  - The top bar now starts with the day of the week and the signed-in user.
  - Logout, Reboot / Restart and Shutdown ask for confirmation first (unsaved work is lost).
  - AUTO COMPLETE: while typing a command, a menu on the right lists the closest commands.  Tab moves into it,
    Up/Down choose, Enter (or a click) types the command - it is NOT run.  Esc leaves the menu.
  - Ctrl+Q: buttons for Logout / Reboot / Shutdown (each confirms).
  - Ctrl+T (inside an app): a Terminal on the right-hand side.  Ctrl+T or Esc closes it; it also closes if the app crashes.
    (Ctrl+T no longer opens the app list - use Shift+Ctrl.)  The Editor now quits with Ctrl+W (Ctrl+Q is the power menu).
  - Clear / Cls / Ctrl+L keep the first lines (the welcome text, or the side terminal's note) at the top.
  - The Ctrl+Q power box and the confirmation boxes were redrawn in the current style and no longer flash.

NEW IN 2.6
-----------
  - The Fullscreen and Window commands are gone (they did not work reliably).
  - Help also lists all the key shortcuts.
  - Only ONE Quill OS can run at a time.  If you open a second one, BOTH stop at once (safety: two systems would write
    the same disk).  Your files are safe; just start Quill OS once more.
  - FORGOT MY PASSWORD: on the login screen type  ?  as the user name.  Then:
      1. type the name of the user who forgot the password,
      2. System or an administrator types THEIR OWN name and password (a user with no password cannot approve),
      3. the forgotten user chooses a new password.
    Only System can reset an administrator's password.  For the System account the recovery key is needed as well
    (if no other administrator exists, the recovery key alone is enough), and a NEW recovery key is made and shown.

HOW IT IS BUILT (honest version)
  * The kernel, login, screen manager, shell and all built-in apps are Quill programs (osimage\system\*.q).
  * A small Python layer (quillos.py) plays the part of the hardware: it keeps the virtual disk, gives every
    app its own Quill interpreter (so a crash or hang only stops that app), and draws to the console.
  * It runs inside a console window on Windows; it is not a boot-from-USB operating system.

BUILD THE .EXE (Windows 10/11, Python 3.8+ installed)
  1. Double-click build.bat               -> dist\QuillOS.exe
  2. Start it with "Boot Quill OS" in the Quill OS Installer.  There is no Desktop shortcut any more.
  3. Right-click its taskbar button while it runs -> "Pin to taskbar".
  No build needed to try it:  launch.bat   (add --here to stay in the current console window).

FIRST START
  A small window asks where to boot: choose Terminal (starts Quill OS) or Kernel (the kernel console, without starting
  the system) in the drop-down box and press Confirm.  Cancel stops booting and closes Quill OS.
  You create an account (a password is optional). After that you log in with it.
  You land on the COMMAND LINE (the home screen). Type Help. Commands ignore capital letters.
  Apps run FULL SCREEN, one at a time, so there are no windows to flicker or lose.
    * Type an app's name (Editor, Files, Calculator, Chess, Checkers, Adventure, Compiler, Task Manager, Installer, Settings) or Run <name>.
    * F12 (or the [F12 Exit] button at the top right) closes the app and returns to what you were doing.
    * Apps started from an app stack up; closing one returns to the one below.
  Listings are clickable: click a file name (it opens in the Editor) or a folder (it opens the listing).
  The look is a 16-colour blue-and-yellow screen; Settings (or "Theme classic|dark|amber") changes it.

BUILT-IN APPS
  Editor   Compiler   Files   Calculator   Hex Color   Chess   Checkers   Adventure   Task Manager   Installer   Settings   (the command line is the home screen)

THE DISK
  All your files and installed apps live in ONE file:  %APPDATA%\QuillOS\quillos.disk
  Default limit 16 MB (Settings -> +/- 8 MB, up to 128 MB). It is saved every 3 seconds and when you shut down
  or log out, always via a temporary file so a crash cannot leave it half-written. Delete the file to start over.
  /system is read-only and rebuilt from the osimage folder every start, so you cannot break the OS itself.

INSTALLING APPS
  * Installer app: Browse... (pick a .q or .qc), or type a path like C:\Users\%USERNAME%\Desktop\app.q + Enter.
  * Terminal:  install C:\path\app.q     (a .qc compiled with the Quill Debugger is turned back into code)
  * Installed apps appear in the Apps list; remove them in the Installer or with  uninstall <name>.
  Writing your own: see APP_GUIDE.txt and examples\ (hello_counter.q, piano.q).

LIMITS
  * No real hardware access, no networking, and no per-user file permissions (accounts only separate home
    folders and logins). Passwords are stored hashed, but this is not a security product.
  * Apps draw one full screen and are driven by events; full-screen ui_* programs (such as the stand-alone Quill Calculator
    or Debugger) cannot run inside it. Quill OS has its own small Calculator app instead.
  * Quill is an interpreter, so heavy apps are slow; one app call is stopped after 3 seconds.
  * Closing the console window without shutting down can lose up to 3 seconds of changes.

  CHESS: type "Chess". Play the engine (levels Easy/Normal/Hard/Master) or a friend. Click a piece then a square, or use
  arrow keys + Enter. Buttons/keys: N new, U undo, F flip, L level, S side/players, H hint, Q quit. F12 leaves the game.
  Master thinks up to ~25 s per move; the OS stays responsive meanwhile. Pieces are shown as letters (K Q R B N P) on chips.
  Not included: saving games, SAN disambiguation in the move list.

  CHECKERS: type "Checkers". English draughts: captures are compulsory, multi-jumps, kings. You are Red (bottom, moves first)
  against the engine (Easy/Normal/Hard/Master) or a friend. Same keys and buttons as Chess. Master can think up to ~12 s.
  Moves are written with the standard 1-32 square numbers (e.g. 21-17, 22x13).

  TETRIS (no longer built in - install the separate tetris.q with Install): type "Tetris". Left/Right move, Down soft drop, D rotate counter-clockwise, F rotate clockwise, P pause, Esc menu.
  Mode A: endless, start level 0-9, level rises every 10 lines (NES speeds and scoring).
  Mode B: clear 25 lines, start level 0-9, height 0-5 (height H starts with H x 3 rows of random blocks). Best scores are
  saved in your home folder (tetris.sav). Needs a window of at least 80 x 24.

  ADVENTURE: type "Adventure". An original quest game (new map, art and code): 20 screens, three castles with locked gates, three
  keys, a sword, a bridge (lets you walk through walls), a magnet, three dragons, a thieving bat and the chalice. Carry the
  chalice into the Gold Castle hall to win. You can carry one thing at a time. Arrows move (hold them), Space picks up / drops,
  P pause, R restart, Esc menu. Games 1-3: easy, standard, random placement. Needs a window of at least 82 x 32.
  On Windows the game reads the real arrow-key state, so holding a key keeps you moving smoothly.

  SOUND (new): beeps for errors, chimes for boot / login / notifications, a crash sound, and a sound API for apps.
  Commands: Volume [0-100]  Mute [on|off]  Beep [Hz] [ms]  Sound [event|on|off].  Settings has a Sound section (volume bar,
  mute, system sounds on/off, test sound).  examples\piano.q shows how an app plays notes.
  Sounds are generated by the program and played through Windows' own audio, so nothing extra needs installing.
  USB DRIVES
    When you plug in a USB drive, a message appears in the Terminal (and a banner on the desktop).
    A drive must be MOUNTED before Quill OS will touch it:
        mount            list detected drives
        mount E:         mount drive E: - it appears as the folder /usb/E
        unmount E:       unmount it (do this before unplugging; "eject" also works)
    Once mounted you can use Dir, Cat, Echo > file, MkDir, Cp, Mv, Del, Import and Export with /usb/E/...
    Limits: text files only (up to 2 MB to open, 8 MB to write); folders cannot be copied or moved
    to/from a drive and whole folders cannot be deleted - do those in Windows.  Unplugging unmounts it.
    Fixed (non-removable) drives are never announced; only an administrator can mount one.
    Importing or exporting to a USB drive's real path (E:\...) also needs it mounted first.

  SWITCHING BETWEEN APPS, SHORTCUTS  (type  Shortcuts  in the Terminal for a reminder)
    Shift+Tab    go back to the previous app - nothing is closed; press it again to return.
    Shift+Ctrl   tap Shift and Ctrl together (press both, let go): a list of all open apps.  Up/Down or Tab choose,
                 Enter switches, 1-9 picks, Esc cancels, or click one.  
    F12          closes the current app (the Terminal itself always stays open).
    Slow tasks (Find, Cp of a folder, Del -r of a folder) show a progress window with a green bar; Esc cancels it.

  THE TOP BAR
    The bar at the top of the screen always shows, from the real computer: FPS (how often Quill OS redraws),
    MEM (memory in use), CPU (processor load), the date (day/month/year) and the time.  The app's name follows it.

  ADMINISTRATOR PERMISSIONS
  * The account called  System  is the system administrator. A new system asks you to choose its password; an older
    system gets the System account the first time it starts (existing users stay, as standard users - including an
    account called Admin, which has no special permissions).
  * Needs administrator permission: AddUser, DelUser, Passwd (setting / changing ANY password, also your own),
    changing system information (the disk size in Settings and files under /systemconfig).
    NOT needed: installing apps with the Installer / Install, themes, volume, the Media (music) folder, your own files.
    Everyone can see the disk size in Settings; the + / - buttons only appear for administrators.
  * The system folder /systemconfig (accounts, settings; it was called /etc before 2.4) is only visible to and
    usable by administrators; other users do not see it at all.
  * Only System can open the read-only /system folder (other users cannot list or read it; apps still start normally).
  * Only System can give or take away administrator permission:  Grant <user>   Revoke <user>.
    Administrators can manage standard users; changing or deleting another administrator needs System.
  * System can not be deleted or modified; only its password can be changed (by System itself).
  * Commands:  Users  Whoami  AddUser <name> [pw]  DelUser <name> [-keep]  Passwd [user] <new pw>  Grant  Revoke.
  * SYSTEM RECOVERY KEY: the first time this installation starts (also an older one that has none), a key made of
    letters, numbers and symbols is shown.  It is needed to change the System password:
        Passwd System <new password>      asks for the key (typed hidden; Esc cancels)
    Every time the System password changes a NEW key is made and shown (the old one stops working).  The key is
    shown only once: click "Copy key to clipboard" and paste it somewhere safe - the window cannot be left until you
    have clicked it.  (If you leave early with F12, the key appears again next time the Terminal opens.)
    Only a scrambled (hashed) copy is stored, so nobody can read the key back, not even System.
  * Lost the key or the System password?  On the real computer run:  py quillos.py --reset-system   (removes the
    password and cancels the old key; the next start shows a NEW key, then set a password with
    Passwd System <new password> - it asks for that key).
  * RESTART: type  Restart  (or Reboot) to restart Quill OS.

  SOUND REPAIR: if sound ever stops working, type  Sound reset  (restarts the audio without closing Quill OS).
  GAME SOUNDS (new): Chess, Checkers and Adventure (and Tetris, if installed) now have sound effects (moves, captures, check, line clears,
  dragons, gates...). They follow the Mute / Volume settings - type  Mute  in the terminal to silence them.
  MUSIC PLAYER (new): type  Player  - plays mp3 / wav (and ogg if your Windows can; see below) from the /media folder,
  which is your real Music folder shown read-only inside Quill OS.  Change it with  Media C:\path\to\music  (Media off to clear).
  Keys: Enter play, Space pause, N / P next / previous, Left / Right seek, H shuffle, R repeat, + / - volume, M mute,
  Esc leaves the player and the music keeps playing (the title bar shows what is playing).  Click the progress bar to seek.
  Terminal:  Music  (status)  Music pause|resume|stop|next|prev|shuffle|repeat  Music <file under /media>.
  NOT TESTED ON REAL WINDOWS AUDIO: playback uses Windows' built-in MCI. mp3 and wav should work; ogg only if a codec is
  installed (a pygame-based ogg player is planned as the next step).
