% USERSPACE-TS(1) | My tools

# NAME

userspace-ts - more than one tailnet at a time, in userspace tailscaleds

# SYNOPSIS

**userspace-ts** [**--config** *file*] **--tailnet** *name* *command* [*arg*...]

**userspace-ts** [**--config** *file*] **tailnets**

**userspace-ts** [**--config** *file*] **connect** [**--check**] *host* [*port*]

**userspace-ts** [**--config** *file*] **pac**

# DESCRIPTION

The system tailscale (tailscaled on Linux, the app on macOS) is on one
tailnet at a time, the *primary* one. **userspace-ts** runs each other tailnet
in its own tailscaled with **--tun=userspace-networking**: no root, no
interface, no changes to the system's routes or DNS, so they don't clash with
the primary or each other (every tailnet hands out addresses from the same
100.64.0.0/10). Each one gets a SOCKS5 proxy on localhost.

Traffic only reaches those tailnets through something that asks for it:

- **ssh**: **connect** as the ProxyCommand. home-manager adds it for each
  tailnet's hosts.
- browsers: the proxy auto-config file **pac** prints, at
  ~/.config/userspace-ts/proxy.pac.
- anything else that takes a SOCKS5 proxy:
  **ALL_PROXY=socks5h://localhost:**_port_.

Things that can't use a proxy (**adb connect**, ping, UDP) only reach the
primary tailnet.

# OPTIONS

**-t**, **--tailnet** *name*
:   The tailnet *command* is for. Not the primary: the system **tailscale**
    is on that one.

**-c**, **--config** *file*
:   The config. Default: **$USERSPACE_TS_CONFIG**, or
    ~/.config/userspace-ts/config.json.

**-h**, **--help**
:   Usage.

# COMMANDS

With **--tailnet**:

**daemon**
:   Run the tailnet's tailscaled. The **userspace-ts-**_name_ user service
    (launchd agent on macOS) does this; there's no need to run it by hand.

*command* [*arg*...]
:   Any **tailscale** command, against the tailnet's tailscaled: **up**,
    **status**, **ip**, **nc**, **ping**, **dns query**, **logout**, and so on.

Without:

**tailnets**
:   Each tailnet in the config: whether it's the primary, its proxy, and its
    tailscaled's state (Running, NeedsLogin, not running, ...).

**connect** [**--check**] *host* [*port*]
:   Connect stdin and stdout to *port* (22) on *host* through the tailnet
    *host* belongs to, for ssh's ProxyCommand. With **--check**, only exit 0
    if one does, for ssh's **Match exec**. See ROUTING.

**pac**
:   Print a proxy auto-config file that sends each tailnet's hosts to its
    proxy and everything else direct.

# ROUTING

Each tailnet but the primary, in the config's order, gets a look at *host*:

1. If *host* matches one of its **domains**, it goes through that tailnet.
2. If *host* is under one of its **searchDomains**, or is a bare name (no
   dot), it goes through that tailnet only when the system resolver can't
   find it. A bare name is tried as *host*.*domain* for each search domain in
   turn. So **ssh nas** connects directly at home, where the LAN's DNS knows
   nas.localdomain, and through the tailnet anywhere else.

The address comes from the tailnet's own DNS (**tailscale dns query**), split
DNS included. **tailscale nc** and the SOCKS5 proxy only know the tailnet's
machine names and ask the system resolver for everything else, so through
the proxy, a name only the tailnet's split DNS knows doesn't resolve.

A host that no tailnet takes is left alone: **connect --check** exits 1 and
ssh connects as usual. The same happens when a tailnet's tailscaled isn't
running or isn't logged in.

# CONFIGURATION

home-manager writes the config from **my.home.tailnets**
(modules/home-manager/tailnets); edit it there, not the file. For example:

```json
{
  "primary": "work",
  "tailnets": {
    "personal": {
      "domains": ["*.tail1234.ts.net"],
      "searchDomains": ["tail1234.ts.net", "localdomain"],
      "proxyPort": 1056
    },
    "work": {
      "domains": ["*.example-corp.ts.net", "*.corp.example.com"],
      "proxyPort": 1055
    }
  }
}
```

**primary**
:   The tailnet the system tailscale is logged into. Switching it means
    logging the system tailscale into the other tailnet too.

**stateDir**
:   Where each tailnet's tailscaled keeps its state and socket, in
    *stateDir*/*name*/. Default: ~/.local/state/userspace-ts.

**tailnets.**_name_**.domains**
:   Host globs (ssh_config and PAC style) that always go through this
    tailnet.

**tailnets.**_name_**.searchDomains**
:   Domains that go through this tailnet when the system can't resolve them,
    and that bare names are tried under.

**tailnets.**_name_**.proxyPort**
:   The SOCKS5 proxy's port on localhost.

The primary's entry isn't used until it stops being the primary.

# FILES

~/.config/userspace-ts/config.json
:   The config.

~/.config/userspace-ts/proxy.pac
:   **userspace-ts pac**'s output, for browsers.

~/.local/state/userspace-ts/*name*/
:   Each tailnet's tailscaled state and socket (tailscaled.sock).

# EXAMPLES

Log in, the first time on each machine (subnet routes need
**--accept-routes**):

    userspace-ts --tailnet personal up --accept-routes

Check on them:

    userspace-ts tailnets
    userspace-ts -t personal status
    journalctl --user -u userspace-ts-personal

Look up a name in the tailnet's DNS:

    userspace-ts -t personal dns query nas.localdomain

One command through a tailnet's proxy:

    ALL_PROXY=socks5h://localhost:1056 curl http://nas.tail1234.ts.net

# SEE ALSO

**tailscale**(1), **tailscaled**(8), **ssh_config**(5)
