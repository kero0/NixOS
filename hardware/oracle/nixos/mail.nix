{
  config,
  lib,
  pkgs,
  ...
}:
let
  # a backup of my mail: pull only, and nothing here ever deletes a message,
  # not even one that's gone from the server. mu indexes it for the agent
  root = "/var/lib/mail";
  maildir = "${root}/maildir";
  muhome = "${root}/mu";
  state = "/var/lib/mail-sync";
  # gmail's all mail has everything once (labels would be copies), outlook has folders
  accounts = {
    kbakheat-gmail = {
      address = "kbakheat@gmail.com";
      host = "imap.gmail.com";
      patterns = [ "[Gmail]/All Mail" ];
    };
    kirolsb5-gmail = {
      address = "kirolsb5@gmail.com";
      host = "imap.gmail.com";
      patterns = [ "[Gmail]/All Mail" ];
    };
    kbakheat3-gatech = {
      address = "kbakheat3@gatech.edu";
      host = "outlook.office365.com";
      patterns = [
        "*"
        "!Junk Email"
        "!Deleted Items"
        "!Outbox"
        "!Drafts"
        "!Conversation History"
        "!Sync Issues*"
      ];
    };
  };

  # the same mutt_oauth2 as on my machines, with the tokens in a file only
  # mail-sync can read (on luks) instead of gpg: there's no agent here
  oauth = pkgs.runCommand "mail-oauth" { } ''
    install -D ${../../../modules/home-manager/email/mutt_oauth2.py} $out/bin/mail-oauth
    substituteInPlace $out/bin/mail-oauth \
      --replace-fail "ENCRYPTION_PIPE = ['gpg', '--encrypt', '--recipient', 'kbakheat@gmail.com']" "ENCRYPTION_PIPE = ['cat']" \
      --replace-fail "DECRYPTION_PIPE = ['gpg', '--decrypt']" "DECRYPTION_PIPE = ['cat']" \
      --replace-fail "#!/usr/bin/env python3" "#!${pkgs.python3}/bin/python3 -I"
  '';
  mbsync = pkgs.symlinkJoin {
    name = "isync-oauth2";
    paths = [ pkgs.isync ];
    nativeBuildInputs = [ pkgs.makeWrapper ];
    postBuild = ''
      wrapProgram $out/bin/mbsync \
        --prefix SASL_PATH : "${pkgs.cyrus_sasl.out}/lib/sasl2:${pkgs.cyrus-sasl-xoauth2}/lib/sasl2"
    '';
  };
  quote = s: ''"${s}"'';
  mbsyncrc = pkgs.writeText "mbsyncrc" (
    ''
      SyncState ${state}/sync/
    ''
    + lib.concatStrings (
      lib.mapAttrsToList (name: a: ''

        IMAPAccount ${name}
        Host ${a.host}
        User ${a.address}
        PassCmd "${oauth}/bin/mail-oauth ${state}/tokens/${name}.json"
        AuthMechs XOAUTH2
        TLSType IMAPS
        CertificateFile /etc/ssl/certs/ca-certificates.crt
        Timeout 120

        IMAPStore ${name}-far
        Account ${name}

        MaildirStore ${name}-near
        Path ${maildir}/${name}/
        Inbox ${maildir}/${name}/INBOX
        SubFolders Verbatim

        Channel ${name}
        Far :${name}-far:
        Near :${name}-near:
        Patterns ${lib.concatMapStringsSep " " quote a.patterns}
        Create Near
        Remove None
        Expunge None
        Sync PullNew PullFlags
        CopyArrivalDate yes
      '') accounts
    )
  );
  names = lib.attrNames accounts;
  # find in the backup, and take things out of it for good
  oracle-mail = pkgs.writeShellScriptBin "oracle-mail" ''
    export MU=${pkgs.mu}/bin/mu MU_HOME=${muhome} MAIL_DIR=${maildir}
    export MAIL_FORGOTTEN=${root}/forgotten MAIL_LOCK=${root}/.lock PATH=${pkgs.util-linux}/bin:$PATH
    exec ${pkgs.python3}/bin/python3 -I ${../agent/oracle_mail.py} "$@"
  '';
in
{
  environment.systemPackages = [ oracle-mail ];

  users = {
    users.mail-sync = {
      isSystemUser = true;
      group = "mail-sync";
      home = state;
    };
    groups = {
      mail-sync = { };
      # may read the backup and its index: the agent, me, and mail-sync outside its unit
      mail-read.members = [
        "agent"
        "mail-sync"
        config.my.user.username
      ];
    };
  };

  systemd = {
    tmpfiles.rules = [
      "d ${root} 0750 mail-sync mail-read -"
      "d ${maildir} 0750 mail-sync mail-read -"
      "d ${muhome} 0750 mail-sync mail-read -"
      # message ids oracle-mail forgot: only root writes it
      "f ${root}/forgotten 0640 root mail-read -"
      # oracle-mail and the sync take turns with mu
      "f ${root}/.lock 0660 mail-sync mail-read -"
    ];
    services.mail-sync = {
      description = "Back up my mail and index it";
      # a deploy mid-sync would cut it off; the next run picks up the new config
      restartIfChanged = false;
      requires = [ "firewall.service" ];
      after = [
        "network-online.target"
        "firewall.service"
      ];
      wants = [ "network-online.target" ];
      path = [
        mbsync
        pkgs.mu
        pkgs.coreutils
        pkgs.findutils
        pkgs.util-linux
        oracle-mail
      ];
      environment = {
        MAIL_ACCOUNTS = lib.concatStringsSep " " names;
        MY_ADDRESSES = lib.concatMapStringsSep " " (n: "--my-address=${accounts.${n}.address}") names;
      };
      serviceConfig = {
        Type = "oneshot";
        User = "mail-sync";
        # what it writes belongs to mail-read. not a setgid dir: RestrictSUIDSGID
        # (rightly) refuses any chmod that keeps a setgid bit
        Group = "mail-read";
        StateDirectory = "mail-sync";
        StateDirectoryMode = "0700";
        ReadWritePaths = [ root ];
        # one per account, put there by hand (see the readme)
        ImportCredential = map (n: "mail-oauth-${n}") names;
        # the first sync of a big mailbox is long, and gmail caps imap at 2.5 GB a day
        TimeoutStartSec = "6h";
        Nice = 10;
        IOSchedulingClass = "idle";
        MemoryMax = "1G";
        # the internet over ipv4 only (the lan has global ipv6), never the lan
        IPAddressAllow = [ "localhost" ];
        IPAddressDeny = [
          "10.0.0.0/8"
          "172.16.0.0/12"
          "192.168.0.0/16"
          "169.254.0.0/16"
          "100.64.0.0/10"
          "fc00::/7"
          "fe80::/10"
          "0.0.0.0/8"
          "224.0.0.0/4"
          "255.255.255.255/32"
        ];
        RestrictAddressFamilies = [
          "AF_INET"
          "AF_UNIX"
        ];
        ProtectSystem = "strict";
        ProtectHome = true;
        PrivateTmp = true;
        PrivateDevices = true;
        NoNewPrivileges = true;
        CapabilityBoundingSet = "";
        RestrictNamespaces = true;
        RestrictRealtime = true;
        RestrictSUIDSGID = true;
        LockPersonality = true;
        ProtectKernelTunables = true;
        ProtectKernelModules = true;
        ProtectKernelLogs = true;
        ProtectControlGroups = true;
        ProtectClock = true;
        ProtectHostname = true;
        ProtectProc = "invisible";
        ProcSubset = "pid";
        SystemCallArchitectures = "native";
        SystemCallFilter = [
          "@system-service"
          "~@privileged @resources"
        ];
        UMask = "0027";
        InaccessiblePaths = [
          "-/nix/var/nix/daemon-socket"
          "-/run/dbus/system_bus_socket"
          "-/run/btrfs-root"
          "-/var/lib/agent-tools"
          "-/var/lib/agent-net"
        ];
      };
      script = ''
        set -u
        mkdir -p -m 700 ${state}/tokens ${state}/sync
        # a token from the credstore is copied in once; after that the copy
        # here is the live one (outlook hands out a new refresh token each
        # time). a different one in the credstore replaces it
        ready=()
        for a in $MAIL_ACCOUNTS; do
          cred=''${CREDENTIALS_DIRECTORY:-/nonexistent}/mail-oauth-$a
          if [ -s "$cred" ]; then
            sum=$(sha256sum < "$cred")
            if [ ! -s ${state}/tokens/$a.json ] || [ "$(cat ${state}/tokens/$a.seed 2>/dev/null)" != "$sum" ]; then
              install -m 600 "$cred" ${state}/tokens/$a.json
              echo "$sum" > ${state}/tokens/$a.seed
              echo "$a: new token from the credstore"
            fi
          fi
          if [ -s ${state}/tokens/$a.json ]; then ready+=("$a"); else echo "$a: no token yet, skipped"; fi
        done
        [ ''${#ready[@]} = 0 ] && exit 0

        rc=0
        # mbsync makes the mailboxes, not the store they go in
        for a in "''${ready[@]}"; do mkdir -p ${maildir}/$a; done
        mbsync -q -c ${mbsyncrc} "''${ready[@]}" || rc=$?
        # whatever did arrive gets indexed either way
        [ -d ${muhome}/xapian ] || mu init --muhome=${muhome} --maildir=${maildir} $MY_ADDRESSES
        flock ${root}/.lock mu index --muhome=${muhome} --quiet || rc=$?
        # a forgotten message can come back (moved to another folder)
        oracle-mail purge || rc=$?
        # mbsync and mu make everything 0600/0700 whatever the umask, so
        # mail-read couldn't see the backup without this
        find ${root} \( -type d ! -perm -g=rx -o -type f ! -perm -g=r -o -perm -g+s \) -exec chmod g+rX,g-s {} +
        [ "$rc" = 0 ] && date +%s > ${state}/last-ok
        exit "$rc"
      '';
    };
    timers.mail-sync = {
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnBootSec = "5min";
        # from the end of the last run, so a long first sync never doubles up
        OnUnitInactiveSec = "15min";
      };
    };
  };
}
