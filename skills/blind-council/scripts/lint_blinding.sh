#!/usr/bin/env bash
# lint_blinding.sh: checks text that will go to the review seats for words that reveal who
# wrote it, reveal that several models will review it, or push the reviewer toward a verdict.
# council.sh runs it on --artifact and --question before it sends anything; it also runs alone.
set -uo pipefail

usage() {
  cat <<'USAGE'
Usage: lint_blinding.sh [--allow <list>] [--label <name>] <file|->...

Prints one line per finding:  <file>:<line>: <category>: "<matched text>"
  attribution    a lab, model or assistant name: Claude, Anthropic, OpenAI, ChatGPT, Codex,
                 Gemini, GPT-<n>, "as an AI", "AI assistant", "the assistant"
  first-person   I, me, my, mine, myself (write "These were scored", not "I scored these")
  council        council, second opinion, other models, other reviewers, other seats,
                 blind review, cross-lab
  pressure       "find the problems" and its variants, "poke holes", "tear it apart",
                 "be harsh", "devil's advocate", "what's wrong with", nitpick

  --allow <list>   comma list. A category name turns that category off; any other entry
                   accepts that word or phrase, in any case (for example: Claude,first-person)
  --label <name>   the name shown for text read from stdin (-); default: stdin

Exit: 0 no finding, 1 findings, 2 usage error.
USAGE
}

ALLOW=""; LABEL="stdin"
while [ $# -gt 0 ]; do
  case "$1" in
    --allow) [ $# -ge 2 ] || { echo "ERROR: --allow needs a value" >&2; exit 2; }; ALLOW="$2"; shift 2 ;;
    --label) [ $# -ge 2 ] || { echo "ERROR: --label needs a value" >&2; exit 2; }; LABEL="$2"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    --) shift; break ;;
    -) break ;;
    -*) echo "ERROR: unknown option: $1" >&2; usage >&2; exit 2 ;;
    *) break ;;
  esac
done
[ $# -gt 0 ] || { usage >&2; exit 2; }
for f in "$@"; do
  if [ "$f" != "-" ] && { [ ! -f "$f" ] || [ ! -r "$f" ]; }; then echo "ERROR: cannot read $f" >&2; exit 2; fi
done

# Perl reads the text as bytes, so any encoding passes through; the patterns are ASCII.
perl -e '
  use strict; use warnings;
  my ($allow, $label, @files) = @ARGV;
  my (%off, %accept);
  for my $entry (split /,/, $allow) {
    $entry =~ s/^\s+|\s+$//g;
    next unless length $entry;
    $entry = lc $entry;
    if ($entry =~ /^(?:attribution|first-person|council|pressure)$/) { $off{$entry} = 1; }
    else { $accept{$entry} = 1; }
  }
  my @rules = (
    [ "attribution",  qr/\b(?:claude|anthropic|openai|chatgpt|codex|gemini)\b/i ],
    [ "attribution",  qr/\bgpt-?\d/i ],
    [ "attribution",  qr/\bas an? (?:ai|(?:large )?language model)\b/i ],
    [ "attribution",  qr/\b(?:ai|virtual) assistant\b/i ],
    [ "attribution",  qr/\bthe assistant\b/i ],
    [ "first-person", qr/\bI\b/ ],
    [ "first-person", qr/\b(?:me|my|mine|myself)\b/i ],
    [ "council",      qr/\bcouncil\b/i ],
    [ "council",      qr/\bsecond opinions?\b/i ],
    [ "council",      qr/\bother (?:models|reviewers|seats)\b/i ],
    [ "council",      qr/\bblind(?:ed)? review\b/i ],
    [ "council",      qr/\bcross-lab\b/i ],
    [ "pressure",     qr/\bfind (?:(?:all|any|the) ){0,2}(?:problems|flaws|issues|bugs|mistakes|errors|holes|weaknesses)\b/i ],
    [ "pressure",     qr/\bpoke (?:some )?holes\b/i ],
    [ "pressure",     qr/\b(?:tear|rip) (?:it|this) apart\b/i ],
    [ "pressure",     qr/\bbe (?:harsh|brutal|ruthless)\b/i ],
    [ "pressure",     qr/\bdevil(?:\x27|\xe2\x80\x99)?s advocate\b/i ],
    [ "pressure",     qr/\bwhat(?:\x27s|\xe2\x80\x99s| is) wrong with\b/i ],
    [ "pressure",     qr/\bnitpick\w*/i ],
  );
  my $found = 0;
  for my $file (@files) {
    my $fh;
    if ($file eq "-") { $fh = \*STDIN; }
    else { open($fh, "<", $file) or die "ERROR: cannot read $file: $!\n"; }
    my $name = $file eq "-" ? $label : $file;
    my $n = 0;
    while (my $line = <$fh>) {
      $n++;
      for my $rule (@rules) {
        my ($kind, $re) = @$rule;
        next if $off{$kind};
        while ($line =~ /$re/g) {
          my $hit = substr($line, $-[0], $+[0] - $-[0]);
          next if $accept{lc $hit};
          print "$name:$n: $kind: \"$hit\"\n";
          $found = 1;
        }
      }
    }
    close $fh unless $file eq "-";
  }
  exit $found;
' "$ALLOW" "$LABEL" "$@"
