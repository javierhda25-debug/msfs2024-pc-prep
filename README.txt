MICROSOFT FLIGHT SIMULATOR 2024 - PC PREPARATION
================================================

This package only gets the PC ready. The game is installed later: do NOT
redeem the product key yet.

Use this on the PC where the game will be installed. Two files, in order:

  1. Run-Prep.cmd      Checks the PC and installs the Xbox app
  2. Run-Install.cmd   Installs updates and drivers

BEFORE YOU START
- Sign in to Windows with the account of the person who will play.
- Connect the PC to the internet and to power.
- Right-click the ZIP and choose "Extract All". Do not run anything from
  inside the ZIP.

If Windows shows a security warning, select Run (or "More info", then "Run
anyway").

STEP 1: Run-Prep.cmd
--------------------
1. Double-click Run-Prep.cmd.
2. If Windows asks for permission to install something, select Yes.
3. Read the summary and fix anything marked FAIL before going on.

  PASS  Meets the recommended specs
  OK    Meets the minimum specs
  WARN  Check it by hand
  FAIL  Fix it before going on
  INFO  Information only

STEP 2: Run-Install.cmd
-----------------------
Double-click Run-Install.cmd and answer Y or N. Pressing Enter means yes.

1. It lists the pending Windows updates and drivers and offers to install
   them. Windows asks for permission and opens a second window. Do not turn
   off the PC while it works.
2. It opens the driver page for the graphics card. Install the driver from
   there, then go back to the script's window and press Enter.

If it says "RESTART THE PC NOW", restart and open Run-Install.cmd again. This
can happen more than once on a new PC.

When it finishes without asking for another restart, the PC is ready. Tell the
person who sent you this package.

WHAT THE SCRIPTS DO NOT DO
- They do not install the game, redeem the key or buy anything.
- They do not sign in to any account or ask for passwords.
- They do not install firmware or BIOS updates, or upgrade the Windows version.
- They do not restart the PC by themselves, delete personal files or send data
  to us.

ONLY WANT TO CHECK, WITHOUT INSTALLING ANYTHING?
Open a terminal in the extracted folder and run:
  .\Run-Prep.cmd -CheckOnly
  .\Run-Install.cmd -CheckOnly

IF SOMETHING FAILS
Send the .log files in this folder to the person who gave you the package. They
include the Windows user name, the computer name and the PC's hardware details.
Do not post them online.
