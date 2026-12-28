def revision:
  if type == "string" and test("\\A[0-9a-f]{40}\\z") then . else null end;

def timestamp($now):
  if type == "number" and . > 0 and . <= $now and floor == .
  then . else null end;

def truthy:
  . != null and . != false and . != 0 and . != "" and . != [] and . != {};

def remote_cache:
  . as $input
  | if .repository == null then {}
    elif .observed != null then
      {repository, revision: .observed, checkedAt: .now, seenAt: .now, reachable: true}
    else
      (if .cache.repository == .repository then .cache else {} end) as $cache
      | {repository, revision: ($cache.revision | revision), checkedAt: .now,
         seenAt: ($cache.seenAt | timestamp($input.now)), reachable: false}
    end;

def status:
  . as {$host, $repository, $deployment, $result, $attempt, $current, $profile,
        $boot_id, $running, $changed_at, $now}
  | (if $repository != null and .remote.repository == $repository then .remote else {} end) as $remote
  | ($remote.checkedAt | timestamp($now)) as $checked
  | ($remote.seenAt | timestamp($now)) as $seen
  | ($remote.revision | revision) as $tip
  | (if $checked == null then "unavailable"
     elif $now - $checked > 1800 then "stale"
     elif ($remote.reachable | truthy | not) or $tip == null then "offline"
     else "fresh" end) as $remote_state
  | $deployment.status as $phase
  | ($deployment.revision | revision) as $managed
  | ($boot_id == $deployment.bootId) as $same_boot
  | ($profile != null and $profile == $deployment.candidate) as $selected
  | ($current != null and $current == $deployment.candidate) as $active
  | ($current != null and $current == $deployment.previous) as $still_previous
  | ($phase == "boot" and $selected and $same_boot and $still_previous and $managed != null) as $pending
  | ($phase == "confirming" and $same_boot and $active and $managed != null
      and $profile != null and $profile == $deployment.previous) as $confirming
  | (if $phase == "switch" and $selected and $active then $managed else null end) as $deployed
  | ($result.revision | revision) as $last_revision
  | ($result.time | timestamp($now)) as $result_at
  | ($result.status == "boot-unhealthy" and $phase == "boot" and ($same_boot | not)
      and $selected and $managed != null and $managed == $last_revision) as $unhealthy
  | ($phase == "boot" and $selected and ($same_boot | not) and $active
      and $managed != null) as $boot_candidate
  | (if $pending or $boot_candidate then $managed else $deployed end) as $comparison
  | ($boot_candidate and ($unhealthy | not)) as $verifying
  | ($phase == "switch" and $managed != null and $deployed == null) as $unmanaged
  | ($running == false and ($unmanaged | not) and $result.status == "failed"
      and $result_at != null and $now - $result_at <= 86400 and $result_at >= $changed_at
      and $result.branch == $attempt.branch and $result.revision == $attempt.revision
      and ($result.branch != "main" or $remote_state != "fresh"
           or $last_revision == null or $last_revision == $tip)) as $failed_attempt
  | {version: 1, host: (($host | strings | select(test("\\A[A-Za-z0-9][A-Za-z0-9.-]{0,252}\\z"))) // null),
     observedAt: $now, remoteState: $remote_state, checkedAt: $checked,
     lastSeenAt: $seen, remoteRevision: $tip, deployedRevision: $deployed,
     pendingRevision: (if $pending or $verifying or $confirming then $managed else null end),
     comparisonRevision: $comparison,
     updateAvailable: (if $comparison != null and $remote_state == "fresh" then $comparison != $tip else null end),
     running: $running, rebootRequired: $pending, verifying: $verifying, confirming: $confirming,
     failed: ($unhealthy or $failed_attempt or
              ($phase == "activating" and $running == false and ($selected or $still_previous))),
     resultAt: $result_at, resultRevision: $last_revision};

if $operation == "poll" then $ARGS.named | remote_cache else status end
