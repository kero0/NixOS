% VPN-RUN(1) | My tools

# NAME

vpn-run - run a program in a network namespace whose only way out is a vpn

# SYNOPSIS

**vpn-run** *name* *command* [*arg*...]

**sudo vpn-netns create** *name* [**--type** *type*] [**--config** *file*] [**--dns** *x*]... [**--exit-node** *host*] [**--yes**]

**sudo vpn-netns edit** *name* [*the same options*]

**sudo vpn-netns delete** *name* [**--yes**]

**sudo vpn-netns list**

**sudo vpn-netns connect** *name* [*openconnect-arg*...]

**sudo vpn-netns tailscale** *name* *tailscale-arg*...

**sudo vpn-netns lan** *name* **allow** *ip-or-cidr*

**sudo vpn-netns lan** *name* **remove** *ip-or-cidr*

**sudo vpn-netns lan** *name* **list**|**off**

# DESCRIPTION

Each namespace is a network namespace, **vpn-**_name_, with nothing in it but
its vpn, unless you allow LAN destinations. **vpn-run** runs *command* in one
as you, with your environment, so a browser or a game still gets wayland and
sound. If the vpn drops, traffic through it stops instead of going out
directly. Explicitly allowed LAN destinations stay reachable until **lan off**.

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

The namespaces aren't in the repo: **my.vpn.enable** only installs the tool.
Each one is made on the host with **vpn-netns create** and kept in
/etc/vpn-netns, which only root may write to; vpn-netns refuses to use the
directory, or a file in it, otherwise.

# COMMANDS

**create** *name*
:   Adds a namespace and starts it. Names are up to 12 of a-z, 0-9 and -. On a
    terminal it asks for what the options don't say: the type, the config to
    import for wireguard and globalprotect (copied in, readable by root
    only), and dns servers and search domains to use instead of the vpn's.
    Off a terminal, or with **--yes**, it takes the defaults, and **--type**
    and **--config** are needed. A wg-quick config is refused unless
    **wg-quick strip** takes it, it has an [Interface] with a PrivateKey and
    an Address, and every [Peer] has a PublicKey. For tailscale it logs in
    (**tailscale up**, which prints the login url) and then offers the exit
    nodes. An existing name is refused.

**edit** *name*
:   The same questions, with the current values as the defaults; an empty
    config answer keeps the current one, **--dns ''** goes back to the vpn's.
    Restarts the namespace.

**delete** *name*
:   Stops the namespace and removes its files; for tailscale it asks before
    removing its login too (**--yes** removes it).

**list**, **status**
:   Each namespace with its type and state: no config, down, up (not
    connected) or connected.

**connect**, **tailscale**
:   See TYPES.

**lan** *name* **allow** *ip-or-cidr*
:   Adds a destination that programs may reach outside the vpn. Only IPv4
    addresses and CIDRs within 10.0.0.0/8, 172.16.0.0/12 or 192.168.0.0/16
    are accepted. A bare address becomes /32; a CIDR is normalized to its
    network. IPv6 LAN access is not supported. New namespaces allow none.

**lan** *name* **remove** *ip-or-cidr*, **revoke** *ip-or-cidr*
:   Removes an exact normalized entry, not a part of a larger allowed range.

**lan** *name* **list**, **off**
:   Lists the allowed destinations, or removes them all. Changes restart the
    namespace and its helpers, not the applications. Programs already running keep their old
    namespace, without its LAN helper; start them again to use the new list.
    **edit** keeps the list even when changing vpn type.

LAN access uses a separate pasta TAP named **lan** for every vpn type. Only
the listed destinations get policy routes through it, ahead of Tailscale's
exit-node routes. There is no LAN default route in the main table. The LAN
table has an unreachable default so a failed helper cannot fall back to the
vpn for these destinations. An output filter accepts only the listed IPv4
destinations on **lan** and drops everything else there, including root's
traffic. The Tailscale uplink and its nonroot drop rule are unchanged.

The LAN helper uses **--runas 0:0** to attach to the root-owned namespace,
retaining root like the Tailscale helper. It forwards through the host's
routing decision, which may itself use a vpn; LAN access does not promise
a physical ethernet path. Entries select destination addresses, not names;
they do not change application DNS or discover local services.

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
    **sudo vpn-netns tailscale** *name* **up** [**--exit-node=**_host_], or
    **edit** to pick another exit node. With an exit node everything goes
    through it; without one programs reach the tailnet and nothing else.

    The uplink runs pasta with **--runas 0:0**, rather than its default
    nobody identity, to attach to the root-owned namespace. This retains
    root in the helper. The attachment change is still unverified on a
    real-root host. The application egress rule stays the same, nonroot
    traffic cannot leave through uplink, and vpn-run still drops privileges.

    Startup waits up to ten seconds for an uplink address and default route
    in the same address family. A failure names
    **vpn-netns-uplink@**_name_**.service**. tailscaled requires that unit
    and stops when it stops.
    The uplink retries after five seconds and pulls in tailscaled on start,
    subject to systemd's start limit. After fixing a persistent failure,
    use **systemctl reset-failed** and **systemctl restart** on the uplink
    unit. Startup itself has a fifteen-second service timeout.

    **up** and **login** refuse inactive namespace, uplink or daemon units
    and name the unit to check with **systemctl status**. They wait up to
    ten seconds for the daemon socket, then pass **--timeout=120s** to
    tailscale unless you supply **--timeout** or **-timeout** yourself. The
    create wizard uses the same bounded wait. **status** and other diagnostics are still
    passed through when startup is broken.

    Each daemon launch seeds a writable /etc/resolv.conf in its private
    /etc for bootstrap lookups, then execs tailscaled in the same process.
    tailscaled can replace that file when it accepts tailnet DNS settings.
    **my.vpn.tailscaleBootstrapDns** defaults to
    **[ "1.1.1.1" "9.9.9.9" ]**, so these queries go to Cloudflare and
    Quad9. Override it with reachable upstream IP addresses if needed.
    It must be nonempty and cannot contain loopback, unspecified,
    IPv4-mapped or MagicDNS addresses. This does not change host DNS or
    the resolver given to applications, whose default stays **100.100.100.100**.

    tailscaled gets out through an uplink that only root in the namespace may
    use. Programs use its resolver, 100.100.100.100, unless **--dns** says
    otherwise; without an exit node it may forward names outside the tailnet
    to the tailnet's nameservers over that uplink, so dns isn't hidden then.
    Its login is in /var/lib/vpn-netns/_name_, and its socket is hidden from
    the programs in it.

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

    sudo vpn-netns create nord --type wireguard --config ~/Downloads/nord.conf
    sudo vpn-netns create school --type globalprotect --config school.conf
    sudo vpn-netns create tailnet --type tailscale --exit-node vpny
    vpn-run nord curl https://ifconfig.me
    vpn-run home ssh nasy
    vpn-run school git clone https://git.example.edu/me/project
    vpn-run nord firefox -P nord --new-instance

# FILES

/etc/vpn-netns/_name_.json
:   The namespace: {"type": ..., "dns": [...], "lan": [...]}. Older files
    without **lan** allow no LAN destinations. A namespace without one isn't
    set up.

/etc/vpn-netns/_name_.conf
:   The wireguard or openconnect config, readable by root only; setup refuses
    one that group or others can read.

/run/vpn-netns/_name_/resolv.conf
:   The namespace's dns.

# SEE ALSO

**ip-netns**(8), **wg-quick**(8), **openconnect**(8), **tailscale**(1), **pasta**(1)
