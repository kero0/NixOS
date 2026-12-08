% VPN-RUN(1) | My tools

# NAME

vpn-run - run a program in a network namespace whose only way out is a vpn

# SYNOPSIS

**vpn-run** *name* *command* [*arg*...]

**sudo vpn-netns status**

**sudo vpn-netns connect** *name* [*openconnect-arg*...]

**sudo vpn-netns tailscale** *name* *tailscale-arg*...

# DESCRIPTION

Each namespace in **my.vpn.namespaces** is a network namespace, **vpn-**_name_,
with nothing in it but its vpn. **vpn-run** runs *command* in one as you,
with your environment, so a browser or a game still gets wayland and sound.
If the vpn drops, the program's traffic stops instead of going out directly.

Names resolve through the namespace's own resolv.conf. nscd and resolved are
hidden from the program, since they'd look names up from the host's network.

Only the network is separate: the program still has your files, wayland and
sound. Unix sockets reach host services whatever namespace you're in, so the
ones that would do networking for the program are hidden too (**my.vpn.hide**):
the session and system bus, so a running firefox doesn't take the url, and
xdg-open and gvfs don't fetch it; systemd --user; nix-daemon; rootful podman
and libvirt; Hyprland's IPC, which can start programs; the host's tailscaled,
avahi, cups and gpg's dirmngr; the emacs daemon, zellij and tmux, which run
code for whoever asks; and ssh's ControlMaster sockets, so ssh doesn't reuse a
connection made outside.

That keeps a program's own traffic in the vpn; it doesn't stop a program that's
trying to get out. It runs as you, among your other processes, and can reach
what they can. For something you don't trust, use **sandbox**(1) with its
network set to the namespace. Start a
browser with its own profile, **-P** *name* **--new-instance**.

Configs aren't in the repo. A namespace with a config only comes up once its
config is on the host, at /etc/vpn-netns/_name_.conf unless the module says
otherwise; **sudo vpn-netns status** says which ones are missing.

# TYPES

**wireguard**
:   A wg-quick config: [Interface] PrivateKey, Address, DNS, MTU and the
    [Peer]s. The WireGuard device is made on the host and moved in, so its
    encrypted traffic goes out the host's network and nothing else can.
    It comes up at boot.

**globalprotect**
:   An openconnect config file of long options, one per line (server=...,
    user=...). **sudo vpn-netns connect** *name* runs openconnect on the host
    and moves its tunnel into the namespace; it stays in the foreground for
    the login, and Ctrl-C disconnects. Until then the namespace has no
    network at all.

**tailscale**
:   Its own tailscaled, logged in separately from the system one:
    **sudo vpn-netns tailscale** *name* **up** [**--exit-node=**_host_]. With an
    exit node everything goes through it; without one programs reach the
    tailnet and nothing else. tailscaled gets out through an uplink that
    only root in the namespace may use. Programs use its resolver,
    100.100.100.100; without an exit node it may forward names outside the
    tailnet to the tailnet's nameservers over that uplink, so dns isn't
    hidden then. It only comes up once /etc/vpn-netns/_name_.conf exists (empty
    is fine). Its login is in /var/lib/vpn-netns/_name_, and its socket is
    hidden from the programs in it.

# EXAMPLES

    vpn-run nord curl https://ifconfig.me
    vpn-run home ssh nasy
    vpn-run school git clone https://git.example.edu/me/project
    vpn-run nord firefox -P nord --new-instance

# FILES

/etc/vpn-netns/_name_.conf
:   The wireguard or openconnect config, readable by root only; setup refuses
    one that group or others can read.

/run/vpn-netns/_name_/resolv.conf
:   The namespace's dns.

# SEE ALSO

**ip-netns**(8), **wg-quick**(8), **openconnect**(8), **tailscale**(1), **pasta**(1)
