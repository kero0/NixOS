# the mail oracle backs up (nixos/mail.nix) and whose own messages the mail
# watcher skips (nixos/agent.nix). gmail's all mail has everything once
# (labels would be copies), outlook has folders
{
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
}
