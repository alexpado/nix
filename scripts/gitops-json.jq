# Validate number spelling before jq can normalize non-JSON input such as +1
# or lose the distinction between an integer and a decimal such as 1e0.
def tokens($ignore_decimals):
  gsub("(?<token>\"(?:[^\"\\\\]|\\\\.)*\"|[^ \t\r\n{}\\[\\],:\"]+)";
       if (.token | startswith("\"")) or .token == "null" or .token == "true" or .token == "false" then .token
       elif .token | test("\\A-?(?:0|[1-9][0-9]*)(?:\\.[0-9]+)?(?:[eE][+-]?[0-9]+)?\\z") then
         if $ignore_decimals and (.token | test("[.eE]")) then "null" else .token end
       else error("Invalid JSON token") end);

def object:
  fromjson | if type == "object" then . else error("Expected a GitOps JSON object") end;

if $format == "observation" then
  try (
    (tokens(false) | object) as $data
    | (tokens(true) | object) as $integers
    | $data | .checkedAt = $integers.checkedAt | .seenAt = $integers.seenAt | .time = $integers.time
  ) catch {}
else
  tokens(false) | object
end
