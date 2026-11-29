# Redacts Orca CLI captures into committable fixtures.
# Input: an array of captures (jq -s). Output: the same array, redacted.
# Keeps the shape and every number; replaces ids, emails, names and user folders with obviously fake values,
# anywhere in a string and in object keys too. One mapping covers all captures, case-folded, so an id names the same
# account in every fixture. capture.sh then runs check-fixtures.sh secrets, which fails on anything this misses.
# Non-Claude providers are dropped: they carry other logins' identities and Switchboard never reads them.
def uuid_re: "[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}";
def email_re: "[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\\.[A-Za-z]+";
# Same name-key pattern as check-fixtures.sh and capture.sh: any key ending in name or label.
def name_keys: "(name|label)$";
# Emails are replaced literally: `+` and `.` in an address must not act as regex syntax.
def escape_re: gsub("(?<c>[.+*?()\\[\\]{}|^$\\\\])"; "\\\(.c)");
def strs: [.. | strings] + [.. | objects | keys[]];
def uuids: [strs[] | scan(uuid_re) | ascii_downcase] | unique;
def emails: [strs[] | scan(email_re) | ascii_downcase | select(test("@([a-z0-9.-]+\\.)?example(\\.com)?$") | not)] | unique;
def names: [.. | objects | to_entries[] | select(.key | test(name_keys; "i")) | .value | strings] | unique;
def pad($n; $w): ($n | tostring) as $s | ("0" * ($w - ($s | length))) + $s;
def claude_only:
  if type == "object" and (.result | type) == "object" and (.result | has("claude")) then
    .result = {claude: .result.claude}
      + (if .result.rateLimits then {rateLimits: (.result.rateLimits | {claude, claudeTarget, inactiveClaudeAccounts})} else {} end)
  else . end;
# Longest first, so a name never replaces part of a longer one.
def by_length: sort_by(-length);

map(claude_only)
| uuids as $u | emails as $e | (names | by_length) as $n
| def red:
    reduce range(0; $u | length) as $i (.; gsub($u[$i]; "00000000-0000-4000-8000-" + pad($i + 1; 12); "i"))
    | reduce range(0; $e | length) as $i (.; gsub($e[$i] | escape_re; "user\($i + 1)@example.com"; "i"))
    | gsub("(?<p>/Users|/home)/[^/\"\\s]+"; "/Users/fakeuser"; "i");
  # A name is replaced whole, and only under a name-like key, so a vocabulary word equal to it ("team") survives.
  # Names go in a first pass: walk is bottom-up, and a name may contain an email ("x@y.com's Organization") that
  # the second pass would change before the name could match.
  def name_fake: . as $v | ($n | index($v)) as $i | if $i == null then $v else "Example Org \($i + 1)" end;
  walk(if type == "object" then with_entries(
         if (.key | test(name_keys; "i")) and (.value | type) == "string" then .value |= name_fake else . end)
       else . end)
  | walk(if type == "string" then red
         elif type == "object" then with_entries(.key |= red)
         else . end)
