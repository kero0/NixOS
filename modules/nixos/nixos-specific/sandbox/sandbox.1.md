% SANDBOX(1) | My tools

# NAME

sandbox - run a program that only sees its own home

# SYNOPSIS

**sandbox-**_name_ [*arg*...]

**sandbox run** *name* [*arg*...]

**sandbox list**

# DESCRIPTION

Each sandbox in **my.sandboxes** runs its program with bubblewrap. The
program gets its own home, ~/.local/share/sandboxes/_name_ unless the module
says otherwise, mounted where your home is, so it saves there and can't read
or overwrite your files. It only sees other paths it's given (**binds**, and
**roBinds** read-only). Put a game in its home and run it from there: started
inside the sandbox's home or a bind, it starts in the same directory, and
anywhere else in its home.

It also gets its own process, IPC and hostname namespaces, a minimal /dev, a
fresh /tmp and /run, and an environment with only HOME, USER, PATH, LANG, TERM
and the display's variables. There's no D-Bus, so it can't ask the desktop
for anything. It dies with **sandbox-**_name_. It can't push input into the
terminal that started it, and when its output goes to a terminal, escape
sequences are shown (as ^[) rather than obeyed, so it can't set the
clipboard or get replies typed into the shell. For the same reason a terminal
on stdin is replaced by /dev/null: to use something interactive, give it a
pipe (**cat |** **sandbox-**_name_ ...).

Per sandbox:

**network**
:   **none** (the default): no network at all. **host**: yours, and with it
    the host's abstract unix sockets, the desktop's Xwayland among them. The
    name of a vpn namespace (see **vpn-run**(1)): only that vpn.

**display**
:   **x11** (the default): a private X server (xwayland-satellite) for just
    this program, since anything on the desktop's shared X server can read
    every other X program's windows and keys. **wayland**: the compositor's
    socket, which trusts the program with Hyprland's virtual keyboard,
    screencopy and clipboard protocols. **none**.

**gpu**
:   On by default: /dev/dri, the drivers, and /sys read-only (hardware ids
    included).

**audio**
:   On by default: PipeWire's sockets, which are all of PipeWire,
    microphones and cameras too. Turn it off for anything you don't trust
    with them.

**input**
:   Off by default: gamepads only, the event devices udev marks as joysticks
    and /dev/input/js*. Not keyboards, hidraw or uinput.

**fhs**
:   On by default: run it in **steam-run**, for prebuilt Linux binaries.

# HOW SAFE IT IS

It keeps a careless or sloppy program away from your files, and, with the
network off, from sending anything anywhere. It isn't a VM: the kernel and the
GPU driver are shared, the wayland compositor and PipeWire are reachable, and
anything in **binds** is fair game. For something you think is actively
malicious, use a virtual machine.

# EXAMPLES

    sandbox-celeste
    cd ~/.local/share/sandboxes/games/Celeste && sandbox-games ./Celeste
    sandbox list

# FILES

~/.local/share/sandboxes/_name_
:   Each sandbox's home: saves and settings. Delete it to start over.

# SEE ALSO

**bwrap**(1), **vpn-run**(1), **steam-run**(1)
