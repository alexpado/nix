def revision:
  type == "string" and test("\\A[0-9a-f]{40}\\z");

def target_repository:
  strings | capture("\\Ahttps://github\\.com/(?<owner>[a-zA-Z0-9_-]{1,39})/(?<name>[a-zA-Z0-9_.-]{1,100})\\.git\\z")
  | select(.name != "." and .name != "..");

def exact_pair($pair):
  .repository == $pair.repository and .base == $pair.base and .target == $pair.target;

def current_pair($snapshot; $repository; $now):
  ($repository | target_repository) as $repo
  | $snapshot
  | select(.remoteState == "fresh" and (.comparisonRevision | revision)
           and (.remoteRevision | revision) and (.checkedAt | type) == "number"
           and .checkedAt <= $now and $now - .checkedAt <= 1800)
  | {$repository, base: .comparisonRevision, target: .remoteRevision,
     apiPath: "\($repo.owner)/\($repo.name)"};

def cached_result($cache; $pair):
  first(($cache.results // [])[] | objects | select(exact_pair($pair) and .previewOrder == "latest")) // null;

def backoff($cache; $pair; $now):
  $cache.failure
  | select(.repository == $pair.repository and (.retryAt | type) == "number" and .retryAt > $now
           and (exact_pair($pair) or .status == "rate-limited")) // null;

def present($snapshot; $cache; $repository; $now):
  (current_pair($snapshot; $repository; $now) // null) as $pair
  | if $pair == null then $snapshot | del(.comparison) else
      ($pair | del(.apiPath)) as $identity
      | $snapshot + {comparison:
          (if $pair.base == $pair.target then
             $identity + {status: "current", checkedAt: $snapshot.checkedAt, relationship: "identical",
                          incoming: 0, outgoing: 0, truncated: false, commits: []}
           else
             cached_result($cache; $pair) //
             (backoff($cache; $pair; $now) as $failure
              | $identity + {status: ($failure.status // "pending"),
                             checkedAt: (if $failure | exact_pair($pair) then $failure.checkedAt else null end),
                             relationship: "unknown", incoming: null, outgoing: null,
                             truncated: false, commits: []})
           end)}
    end;

def request($snapshot; $cache; $repository; $now):
  current_pair($snapshot; $repository; $now) as $pair
  | select($snapshot.comparison.repository == $repository and $pair.base != $pair.target
           and cached_result($cache; $pair) == null
           and backoff($cache; $pair; $now) == null)
  | $pair;

def count:
  type == "number" and . >= 0 and . <= 2147483647 and floor == .;

# Limit Unicode codepoints and remove control/bidi overrides before publishing.
def display_text($limit; $multiline):
  .[:$limit] | explode
  | map(select((. >= 32 and (. < 127 or . >= 160) and . != 1564 and . != 8206 and . != 8207
                and (. < 8232 or . > 8238) and (. < 8294 or . > 8297))
               or ($multiline and . == 10)))
  | implode;

def commit:
  . as $entry
  | select((.sha | revision) and (.commit.message | type) == "string")
  | (.commit.message[:2048] | gsub("\r\n?"; "\n")) as $message
  | ($message | index("\n")) as $break
  | {sha, subject: ($message[:($break // ($message | length))] | display_text(160; false)
                    | if length == 0 then "(No subject)" else . end),
     body: (if $break == null then null
            else $message[$break + 1:] | display_text(1024; true)
                 | gsub("\\A\\n+|\\n+\\z"; "") | select(length > 0) // null end),
     bodyTruncated: ($break != null and (($entry.commit.message | length) > 2048
                                       or ($message | length) - $break - 1 > 1024)),
     author: ((($entry.commit.author.name // $entry.author.login) | strings
               | display_text(80; false) | select(length > 0)) // "Unknown author"),
     timestamp: ((try (($entry.commit.committer.date // $entry.commit.author.date)
                      | strings | select(length == 20) as $date | fromdateiso8601
                      | select(. > 0 and . <= 253402300799 and todateiso8601 == $date)) catch null) // null)};

def response($pair; $now; $page):
  . as $raw
  | select(.base_commit.sha == $pair.base and (.ahead_by | count) and (.behind_by | count)
           and .total_commits == .ahead_by and (.commits | type) == "array"
           and ($page | count) and $page >= 1
           and ($page == 1 or ($page - 1) * 20 < .ahead_by)
           and (.commits | length) == ([20, (.ahead_by - ($page - 1) * 20)] | min))
  | (if .ahead_by == 0 and .behind_by == 0 then "identical"
     elif .behind_by == 0 then "ahead"
     elif .ahead_by == 0 then "behind"
     else "diverged" end) as $relationship
  | select(.status == $relationship and $relationship != "identical")
  | [.commits[] | commit] as $commits
  | select(($commits | length) == ($raw.commits | length)
           and ($commits | unique_by(.sha) | length) == ($commits | length)
           and ($raw.ahead_by == 0 or $raw.ahead_by > $page * 20 or any($commits[]; .sha == $pair.target)))
  | ($pair | del(.apiPath)) + {status: "current", checkedAt: $now, relationship: $relationship,
      incoming: $raw.ahead_by, outgoing: $raw.behind_by, truncated: ($raw.ahead_by > 20), commits: $commits};

if $operation == "present" then present(.[0]; .[1]; $ARGS.named.repository; $now)
elif $operation == "request" then request(.[0]; .[1]; $ARGS.named.repository; $now)
elif $operation == "response" then select(length == 1) | .[0] | response($ARGS.named.pair; $now; ($ARGS.named.page // 1))
else error("Unknown GitOps comparison operation") end
