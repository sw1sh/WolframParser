---
Template: Symbol
Name: StringPatternProgram
Context: Wolfram`Parser`StringPatterns`
ContextPath: [Wolfram`Parser`, Wolfram`Parser`StringPatterns`]
Paclet: Wolfram/Parser
URI: Wolfram/Parser/ref/StringPatternProgram
Keywords: [string pattern, StringExpression, StringCases, StringMatchQ, regular expression, backtracking, character class]
SeeAlso: [StringPatternMatches, StringExpression, StringCases, StringMatchQ, StringReplace, RegularExpression]
RelatedGuides: [WolframParser]
---

## Usage

<code>[StringPatternProgram]()[*patt*]</code> gives the program of the string pattern *patt*, an object from which [StringPatternMatches]() finds the matches of *patt* as Wolfram 15's String functions find them.

## Details & Options

- A program matches its pattern as Wolfram 15 does:
  - the alternatives in the order given, the first that matches taken, a literal `""` among them, where Wolfram 15 tries a literal `""` after the others, and in [Shortest]() before them [W15 bug];
  - a repeat the longest first, and every repeat in [Shortest]() the shortest first, those of [NumberString]() too, where Wolfram 15 leaves [NumberString]()'s longest [W15 bug];
  - a test of [PatternTest]() on each character that its pattern matched;
  - <code>[Except]()[*c*, *p*]</code> as *p* after a character that *c*, a pattern of one character, does not match;
  - a name that occurs again, after it on the way a match goes, as the text it matched first;
  - the names of a repeated part as the text they matched the first time round.
- The classes of characters, such as [LetterCharacter](), [DigitCharacter]() and [WhitespaceCharacter](), are Wolfram 15's at every code point, as the paclet records them, but for two: [DigitCharacter]() is `0` to `9` alone, as [DigitQ]() is, and [WordCharacter]() a letter, as [LetterQ]() takes one, or one of them, where Wolfram 15 matches the decimal digits of every script and numbers such as `²` and `½` too [W15 bug]. A [RegularExpression]()'s `\d` keeps Wolfram 15's digits.
- The properties of a program are:

| Property | Value |
|---|---|
| `"Pattern"` | the pattern *patt* |
| `"Program"` | the program, or [None]() if *patt* has a part that no program has |
| `"Ways"` | the program of every way, which the mode `"All"` of [StringPatternMatches]() matches: alternatives of single characters a way each, where Wolfram 15 counts them so |
| `"Regex"` | `{regex, names}`: a POSIX extended regular expression that means what *patt* does, for a host's C library to match, and for each group it opens the name of *patt* that holds it, <code>[HoldComplete]()[*x*]</code>, the number of a group of a [RegularExpression](), or [None](); [None]() if no regex means the same. A [RegularExpression]()'s regex means what it does on a text of ASCII characters, its classes those characters of them; it has none where POSIX has no part of it or reads one otherwise: a repeat of the shortest first, an atomic group or a possessive repeat, a lookaround, a conditional, a backreference, `$`, `\Z`, a word boundary, or an anchor of a line |
| `"RegexLike"` | whether a regex's leftmost longest match finds the matches the program finds |
| `"RegexFinds"` | whether a regex finds a match wherever the program has one |
| `"Class"` | `{test, min, max}` for a pattern of one character class or a repeat of one, else [None]() |
| `"IgnoredRestrictions"` | the later occurrences <code>[HoldForm]()[*x* : *p*]</code> of a name on a match's way whose pattern *p*, not a blank, the matcher ignores, as Wolfram 15 warns of them with `StringExpression::cond` |
| `"Declined"` | [None]() where the pattern has a program, else what it has that no program has, such as `"recursion"` or `"a lookbehind of no fixed length"`, or `"a regex Wolfram 15 does not take"` |
| `"Run"` | `{test, min}` for a repeat of one character class from *min* times on, as many as there are, else [None]() |
| `"ClassCodes"` | for a pattern of one character class, its codes below 65536 as a packed table of 1 and 0 by code + 1, else [None]() |
| `"Properties"` | the properties |

- A [RegularExpression]() matches as Wolfram 15 matches it: Perl's syntax, the classes of characters Unicode's, `"."` no newline and `$` the end or before a newline that ends the text, each group holding what it matched last, which a rule's `"$n"` takes. A call of a group, `(?1)`, `(?-1)`, `(?+1)`, `(?&name)`, `(?P>name)` or `\g<1>`, matches the group's pattern again where it stands, recursively too: its first way alone, since Wolfram 15's calls are atomic, and the groups after it are as they were before it.
- `(?(1)yes|no)` matches `yes` if group 1 has matched, even if it matched an empty string, and `no` otherwise. The second branch in `(?(1)yes)` is empty. The test can name any group by number. The POSIX class `[[:ascii:]]` matches codes 0 through 127 even under `(?i)`. The form `[[:^ascii:]]` matches their complement, as for the other POSIX classes.
- A pattern has no program if it has a part that is no string pattern, a repeat of an anchor such as [StartOfString](), an [Except]() of a pattern of more than one character, or a [RegularExpression]() with a call of the whole regex, `(?R)`, a call that may come round to its group again before a character, a call of a group in a larger pattern, whose groups Wolfram 15 counts in the whole of it, a conditional other than a numbered group test, a branch reset, a verb, a callout, `\G`, `\K`, `\C`, `\X`, a script of `\p` or a possessive repeat of a part that may match nothing.
- A kernel builds its String functions of patterns on [StringPatternProgram]() and [StringPatternMatches]().

## Basic Examples

The program of a letter followed by digits:

```wl
prog = StringPatternProgram["a" ~~ DigitCharacter ..]
```

A regex's leftmost longest match finds what the program finds:

```wl
prog["RegexLike"]
```

<!-- => True -->

## Scope

The properties of a program:

```wl
prog["Properties"]
```

<!-- => {"Pattern", "Program", "Ways", "Regex", "RegexLike", "RegexFinds", "Class", "Run", "IgnoredRestrictions", "Declined", "ClassCodes"} -->

A regex takes the longest of its alternatives, and a pattern the first, so a regex does not match as these alternatives do:

```wl
StringPatternProgram["a" | "ab"]["RegexLike"]
```

<!-- => False -->

It still finds a match wherever they have one:

```wl
StringPatternProgram["a" | "ab"]["RegexFinds"]
```

<!-- => True -->

A repeat of more than one character can give characters to a later part, and a regex's leftmost longest match takes them, so a regex does not match as it does:

```wl
StringPatternProgram["a"... ~~ "ab"... ~~ "b"]["RegexLike"]
```

<!-- => False -->

The regex of a pattern, with the name that holds each group it opens:

```wl
StringPatternProgram[x : DigitCharacter ~~ "." ~~ DigitCharacter ..]["Regex"]
```

<!-- => {"([[:digit:]])\\.[[:digit:]]+", {HoldComplete[x]}} -->

A bracket expression as POSIX reads one, where a backslash is a character as any other, a `]` comes first and a `-` last:

```wl
StringPatternProgram[{"-", "a", "]"}]["Regex"]
```

<!-- => {"[]a-]", {}} -->

The regex of a [RegularExpression]() on ASCII text, its classes brackets of POSIX's classes and of characters, `.` every character but a newline:

```wl
StringPatternProgram[RegularExpression["\\w+@[^.]+\\..*"]]["Regex"]
```

<!-- => {"[[:alnum:]_]+@[^.]+\\.[^\n]*", {}} -->

A repeat of one class, from once on, runs as far as its characters go:

```wl
Last[StringPatternProgram[WhitespaceCharacter ..]["Run"]]
```

<!-- => 1 -->

The codes below 65536 of a class of one character, here the 44 that Wolfram 15 takes as whitespace:

```wl
Total[StringPatternProgram[WhitespaceCharacter]["ClassCodes"]]
```

<!-- => 44 -->

The later occurrences of a name whose patterns the matcher ignores, matching the text of the first occurrence, of which Wolfram 15 warns with `StringExpression::cond`:

```wl
StringPatternProgram[(x : LetterCharacter) ~~ (x : DigitCharacter) ~~ x_]["IgnoredRestrictions"]
```

<!-- => {HoldForm[x : DigitCharacter]} -->

A regular expression's matches, its groups bound by their numbers:

```wl
StringPatternMatches["ab12 cd3", {StringPatternProgram[RegularExpression["([a-z]+)(\\d+)"]]}, "Each"]
```

<!-- => {{0, 4, 1, {1 -> "ab", 2 -> "12"}}, {5, 8, 1, {1 -> "cd", 2 -> "3"}}} -->

A call of a group matches the group's pattern again, here within itself, for brackets nested to any depth:

```wl
StringPatternMatches["x [a [b [c]]] y", {StringPatternProgram[RegularExpression["(\\[(?:[^\\[\\]]|(?1))*\\])"]]}, "Each"]
```

<!-- => {{2, 13, 1, {1 -> "[a [b [c]]]"}}} -->

A call of the whole regex has no program, since Wolfram 15 takes it with what it puts around the regex:

```wl
StringPatternProgram[RegularExpression["\\((?R)?\\)"]]["Program"]
```

<!-- => None -->

What it declines:

```wl
StringPatternProgram[RegularExpression["\\((?R)?\\)"]]["Declined"]
```

<!-- => "a call of the whole regex, which Wolfram 15 takes with what it puts around the regex" -->

A backreference in a caseless regex matches its group's text in any case:

```wl
StringTake["aAbB", {#[[1]] + 1, #[[2]]}] & /@ StringPatternMatches["aAbB", {StringPatternProgram[RegularExpression["(?i)(\\w)\\1"]]}, "Each"]
```

<!-- => {"aA", "bB"} -->

## Properties and Relations

[StringPatternMatches]() finds the matches of a program:

```wl
matches = StringPatternMatches["a1b22a3", {prog}, "Each"]
```

<!-- => {{0, 2, 1, {}}, {5, 7, 1, {}}} -->

Their texts are those that [StringCases]() gives:

```wl
StringTake["a1b22a3", {#[[1]] + 1, #[[2]]}] & /@ matches
```

<!-- => {"a1", "a3"} -->

```wl
StringCases["a1b22a3", "a" ~~ DigitCharacter ..]
```

<!-- => {"a1", "a3"} -->

[DigitCharacter]() is `0` to `9` alone, as [DigitQ]() is, where Wolfram 15 takes the decimal digits of every script [W15 bug]:

```wl
StringTake["1\:0661\:0662\:0663 2", {#[[1]] + 1, #[[2]]}] & /@ StringPatternMatches["1\:0661\:0662\:0663 2", {StringPatternProgram[DigitCharacter ..]}, "Each"]
```

<!-- => {"1", "2"} -->

## Possible Issues

In <code>[Except]()[*c*, *p*]</code>, Wolfram 15 matches the strings of *p* as the text of a regular expression, where a program matches them as text:

```wl
StringCases["aa+", Except["x", "a+"]]
```

<!-- => {"aa"} -->

```wl
StringTake["aa+", {#[[1]] + 1, #[[2]]}] & /@ StringPatternMatches["aa+", {StringPatternProgram[Except["x", "a+"]]}, "Each"]
```

<!-- => {"a+"} -->
