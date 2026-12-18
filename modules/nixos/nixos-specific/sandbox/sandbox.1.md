% SANDBOX(1) | My tools

# NAME

sandbox - run a program that only sees its own home

# SYNOPSIS

**sandbox-**_name_ [*arg*...]

**sandbox run** *name* [**\-\-exec** *command*] [*arg*...]

**sandbox create** *name* [*options*]

**sandbox edit** *name* [*options*]

**sandbox delete** *name* [**\-\-yes**] [**\-\-keep-home**]

**sandbox list**

# DESCRIPTION

Each sandbox runs its program with bubblewrap. The program gets its own
home, ~/.local/share/sandboxes/_name_ unless you give it another, mounted
where your home is, so it saves there and can't read or overwrite your files.
It only sees other paths it's given (**binds**, and **roBinds** read-only).
Put a game in its home and run it from there: started inside the sandbox's
home or a bind, it starts in the same directory, and anywhere else in its
home.

It also gets its own process, IPC and hostname namespaces, a minimal /dev, a
fresh /tmp and /run, and an environment with only HOME, USER, PATH, LANG, TERM
and the display's variables. There's no access to the host's D-Bus, so it
can't ask the desktop for anything; graphical sandboxes get a private,
sandbox-local D-Bus session providing only `xdg-desktop-portal-gtk` (for
file pickers scoped to the sandbox). It dies with **sandbox-**_name_. It can't push input into the
terminal that started it, and when its output goes to a terminal, escape
sequences are shown (as ^[) rather than obeyed, so it can't set the
clipboard or get replies typed into the shell. For the same reason a terminal
on stdin is replaced by /dev/null: to use something interactive, give it a
pipe (**cat |** **sandbox-**_name_ ...).

# COMMANDS

**run** *name* [*arg*...]
:   Run its command with the arguments after it, or, for a sandbox without
    a command, the arguments as the command. **\-\-exec** *command*
    [*arg*...] runs that instead of its command. **sandbox-**_name_ is
    **sandbox run** _name_.

**create** *name*
:   Make a sandbox. On a terminal it asks for everything not given as an
    option; otherwise, or with **\-\-yes**, the rest is the defaults. It
    writes the settings, makes the home and the **sandbox-**_name_
    launcher, and, if asked, a desktop entry. Names are letters, digits,
    **-** and **\_**; an existing name is refused.

**edit** *name*
:   The same questions and options, with its settings as the defaults.
    The launcher and desktop entry are written again.

**delete** *name*
:   Remove its settings, launcher and desktop entry. Its home is removed
    only with **\-\-yes** or when you say so on the terminal, never with
    **\-\-keep-home**, and only if it's in ~/.local/share/sandboxes.

**list**
:   The sandboxes and what they get.

**add** *name* *pkg*...
:   Install Nix packages into a host-managed profile for *name*
    (`~/.local/state/sandboxes/`*name*`/profile`), prepending its `bin` to
    **PATH** and `share` to **XDG_DATA_DIRS** inside the sandbox (read-only;
    works even with `--network none`). Bare names expand to `nixpkgs#`*pkg*;
    flake refs (e.g. `nixpkgs#ffmpeg`, `github:owner/repo#pkg`) are passed
    through. You can also declare packages in Nix via
    **my.sandbox.packages.**_name_.

**remove** *name* *pkg*...
:   Remove packages from *name*'s sandbox profile.

**packages** *name*
:   List Nix packages installed in *name*'s sandbox profile (and any declared
    in **my.sandbox.packages.**_name_).

# OPTIONS

For **create** and **edit**:

**\-\-command** *command*
:   What it runs, with its arguments after. ~ is your home. Empty: the
    arguments are the command.

**\-\-home** *path*
:   Its home.

**\-\-bind** *path*, **\-\-ro-bind** *path*
:   A path it can change, or only read, at the same place. Paths are
    absolute or in ~; a missing one is an error when it runs. Each option
    replaces the list: give all of them.

**\-\-network** *network*
:   **none** (the default): no network at all. **host**: yours, and with it
    the host's abstract unix sockets, the desktop's Xwayland among them. The
    name of a vpn namespace (see **vpn-run**(1)): only that vpn. When
    **vpn-netns list** can answer, the name has to be one it lists.

**\-\-display** *display*
:   **x11** (the default): a private X server (xwayland-satellite) for just
    this program, since anything on the desktop's shared X server can read
    every other X program's windows and keys. **wayland**: the compositor's
    socket, which trusts the program with Hyprland's virtual keyboard,
    screencopy and clipboard protocols. **both**: the Wayland socket plus a
    private xwayland-satellite X server (for Wayland apps that also launch
    X11-only programs like UE5 games). **none**.

**\-\-gpu**, **\-\-no-gpu**
:   On by default: /dev/dri, the drivers, and /sys read-only (hardware ids
    included).

**\-\-audio**, **\-\-no-audio**
:   On by default: PipeWire's sockets, which are all of PipeWire,
    microphones and cameras too. Turn it off for anything you don't trust
    with them.

**\-\-input**, **\-\-no-input**
:   Off by default: gamepads only, the event devices udev marks as joysticks
    and /dev/input/js*. Not keyboards, hidraw or uinput.

**\-\-fhs**, **\-\-no-fhs**
:   On by default: run it in **steam-run**, for prebuilt Linux binaries.

**\-\-desktop**, **\-\-no-desktop**
:   A desktop entry, for the app launcher. Only for a sandbox with a
    command; off by default.

**\-\-yes**
:   Ask nothing.

# HOW SAFE IT IS

It keeps a careless or sloppy program away from your files, and, with the
network off, from sending anything anywhere. It isn't a VM: the kernel and the
GPU driver are shared, the wayland compositor and PipeWire are reachable, and
anything in **binds** is fair game. A bind of ~/.config, ~/.local or your
home lets it change its own settings, its launcher or your shell's, and so
get out. For something you think is actively malicious, use a virtual
machine.

# WRAPPERS IN NIX

**my.wrappers.**_name_ pins a program to one namespace or sandbox:

    my.wrappers.school-firefox = {
      package = pkgs.firefox;
      vpn = "school";
      args = [ "-P" "school" "--new-instance" ];
      desktop = true;
    };
    my.wrappers.firefox = { overlay = true; sandbox = "browser"; };

Without **overlay** it's installed as _name_ (or _name_-_program_ for each of
several programs), with a desktop entry if asked. With **overlay**, pkgs._name_
itself is replaced, so every module using it gets the pinned one. Either way it
refuses to start when the namespace or sandbox doesn't exist, so it never runs
outside it. Tools nixpkgs builds use (curl, git, ...) can't be overlaid. A
system service can't use an overlaid package pinned to a vpn: only you can
enter the namespaces.

# EXAMPLES

## Browsers in Nix

**my.sandbox.browsers** is a list of browser and sandbox pairs, empty by
default. It needs **my.sandbox.enable**:

    my.sandbox.browsers = [
      { sandbox = "main"; browser = "chromium"; }
      { sandbox = "games"; browser = "vivaldi"; }
    ];

Browsers are **chromium** or **vivaldi**. Sandbox names start with a letter
or digit, followed by letters, digits, **-** or **\_**. Duplicate pairs are
an error. Each pair adds a **my.wrappers** entry with a desktop launcher,
without an overlay. The commands above are **chromium-main** and
**vivaldi-games**, and their desktop names end with **(main)** and
**(games)**.

When the user's Home Manager browser is enabled and has a **finalPackage**,
the launcher uses it, including its command line arguments. Otherwise it
uses the nixpkgs browser package. Home Manager's browser settings and
extensions in the host home are not automatically exposed inside the
sandbox.

These entries don't create a sandbox, its home or its JSON settings. Run
**sandbox create main** and **sandbox create games** first. The launchers
refuse to run until their sandbox exists. Choose networking with
**sandbox create** or **sandbox edit**; no network setting comes from the
sandbox's name. The JSON settings and sandbox homes stay managed by those
commands.

## File managers in Nix

**my.sandbox.fileManagers** is a list of sandbox names, empty by default. It
needs **my.sandbox.enable**:

    my.sandbox.fileManagers = [ "games" "games-offline" ];

Each name adds a **my.wrappers** entry (**files-**_name_) wrapping Thunar with
**thunar-archive-plugin** and **file-roller**, plus a desktop launcher whose
name ends with **(**_name_**)**. Right-click **Extract Here** and
double-clicking extracted binaries both run inside that sandbox.

Sandboxes also set **XDG_CONFIG_DIRS** and **XDG_DATA_DIRS** to built-in
default apps (Thunar for folders / browser "Show in folder", immediate
extraction via File Roller when double-clicking archives, Wine for Windows
`.exe`/`.msi`, mpv for media, feh for images, zathura for PDFs, and mousepad
for text) and Thunar custom actions (**Execute Script** and **Open Terminal
Here**) so opening files, folders, or scripts from inside a sandbox stays
inside it.

For untrusted games that shouldn't share the browser's network or profile,
bind a shared dropbox folder into both sandboxes and extract/launch from the
offline one:

    mkdir -p ~/Games/inbox
    sandbox edit games --bind ~/Games/inbox
    sandbox create games-offline --network none --input --bind ~/Games/inbox --yes

## Other programs

    sandbox create games --input
    cd ~/.local/share/sandboxes/games/Celeste && sandbox-games ./Celeste
    sandbox create celeste --command ~/Games/celeste/Celeste \
      --bind ~/Games/celeste --desktop --yes
    sandbox edit celeste --network home
    sandbox list

# FILES

~/.config/sandboxes/_name_.json
:   Its settings: **command** (null for none), **home**, **binds**,
    **roBinds**, **network**, **display**, **gpu**, **audio**, **input** and
    **fhs**, as the options above. Missing ones take the defaults; unknown
    ones are an error. $XDG_CONFIG_HOME instead of ~/.config if set.

~/.local/bin/sandbox-_name_
:   Its launcher.

~/.local/share/applications/sandbox-_name_.desktop
:   Its desktop entry, if it has one ($XDG_DATA_HOME if set).

~/.local/share/sandboxes/_name_
:   Its home, by default: saves and settings. Delete it to start over.

# SEE ALSO

**bwrap**(1), **vpn-run**(1), **steam-run**(1)
