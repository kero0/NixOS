{ lib }:
let
  inherit (builtins)
    elemAt
    filter
    isList
    listToAttrs
    match
    readFile
    ;
in
listToAttrs
<| map (image: {
  name = elemAt image 1;
  value = elemAt image 0;
})
<| filter isList
<| map (match "FROM ([^ ]+) AS ([a-z0-9-]+)")
<| lib.splitString "\n"
<| readFile ./images/Dockerfile
