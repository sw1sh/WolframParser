---
Template: Symbol
Name: LinearBoxes
Context: Wolfram`Parser`Languages`WolframLanguage`
ContextPath: [Wolfram`Parser`]
Paclet: Wolfram/Parser
URI: Wolfram/Parser/ref/LinearBoxes
Keywords: [linear syntax, boxes, MakeExpression, RowBox, SuperscriptBox, FractionBox, parser zoo]
SeeAlso: [WolframLanguageHeld, WolframLanguageHeldNext, MakeExpression, RowBox, ToExpression]
RelatedGuides: [ParserZoo]
---

## Usage

<code>[LinearBoxes]()[*boxes*]</code> stands for a group of boxes that Wolfram Language source asks to be read as input, *boxes* the group's boxes, in what [WolframLanguageHeld]() and [WolframLanguageHeldNext]() read.

## Details & Options

- Wolfram Language source can hold boxes written as text, linear syntax: a group that a backslash and an opening parenthesis open and a backslash and a closing parenthesis close. A backslash and an exclamation mark before the group ask for it to be read as input; blanks and comments may come between them. Before nothing, they are a group not closed; before any other token, reading stops past that token.
- Inside a group, a backslash before a caret, an underscore, a percent sign, an ampersand, a plus sign, a slash or an at sign builds a superscript, a subscript, the third box of a script, the subscript of a superscript, or a root, an overscript, an underscript, a fraction or a square root from the boxes beside it. A backslash before an asterisk reads the input after it as boxes, a backslash before a backtick gives the boxes after it the form before it, [StandardForm]() where there is none, and a backslash before a space, `t` or `n` is a space, a tab or a newline. A string is one token, its backslashes and parentheses its own characters; one not closed leaves the source incomplete. The rest is a row of tokens, nested as the operators between them nest. The sign of an integral, and a sign with its limits after it of an integral, a sum or a product, takes the rest of its product as its operand, one box; one with an exponent stays in the row.
- A group alone reads as its boxes, as the kernel's reader reads it. A group read as input reads as `LinearBoxes` of its boxes, where the kernel's reader gives the expression <code>[ToExpression]()[*boxes*, [StandardForm](), [HoldComplete]()]</code> holds, its inputs one compound expression, so that a program reading source makes it with its own [ToExpression](). Boxes that do not read are a syntax error of the source.
- A group whose text is no linear syntax, such as one with a backslash and a percent sign after no script, or a backslash and an asterisk before no string and no name with its brackets, reads as `LinearBoxes` of a [Failure]() whose `"Position"` is the character of the group where reading stops, `"End"` the character past its token there, and `"Escape"` whether that token is an escape of linear syntax read outside it. It too is a syntax error of the source.
- Inside a group, a backslash and an exclamation mark before a group, blanks between them, ask for that group to be read as input: it is `LinearBoxes` of its boxes among the boxes around it, which the kernel's reader reads first. Right before a backslash and a caret, an underscore, a slash, an ampersand or a plus sign, they are a box of their own, the character U+F7C1 they stand for; before any other token, reading stops at that token, the caret past it where it begins an expression and at it otherwise.
- `LinearBoxes` has no definitions; it holds the boxes as they are.

## Basic Examples

A superscript written as linear syntax and read as input:

```wl
held = WolframLanguageHeld["\\!\\(x\\^2\\) + 1"]
```

<!-- => {HoldComplete[LinearBoxes[SuperscriptBox["x", "2"]] + 1]} -->

The expression the kernel's reader gives in its place:

```wl
Cases[held, LinearBoxes[b_] :> ToExpression[b, StandardForm, HoldComplete], Infinity]
```

<!-- => {HoldComplete[x^2]} -->

## Scope

A group not read as input is its boxes, a row nested as its operators nest:

```wl
WolframLanguageHeld["\\(a + b c\\)"]
```

<!-- => {HoldComplete[RowBox[{"a", "+", RowBox[{"b", "c"}]}]]} -->

Scripts, roots and fractions:

```wl
WolframLanguageHeld["\\(x\\_i\\^2 + \\@y\\/z\\)"]
```

<!-- => {HoldComplete[RowBox[{SuperscriptBox[SubscriptBox["x", "i"], "2"], "+", FractionBox[SqrtBox["y"], "z"]}]]} -->

A backslash and a percent sign after a superscript give it a subscript:

```wl
WolframLanguageHeld["\\(x\\^2\\%i\\)"]
```

<!-- => {HoldComplete[SubsuperscriptBox["x", "i", "2"]]} -->

An integral's sign and its operand, the rest of its product, the integral within it a factor of its own:

```wl
WolframLanguageHeld["\\(\\[Integral] x \\[DifferentialD]x \\[Integral] y \\[DifferentialD]y\\)"]
```

<!-- => {HoldComplete[RowBox[{"\[Integral]", RowBox[{"x", RowBox[{"\[DifferentialD]", "x"}], RowBox[{"\[Integral]", RowBox[{"y", RowBox[{"\[DifferentialD]", "y"}]}]}]}]}]]} -->

Input after a backslash and an asterisk is read as boxes:

```wl
WolframLanguageHeld["\\!\\(\\*FractionBox[\"1\", \"2\"]\\)"]
```

<!-- => {HoldComplete[LinearBoxes[FractionBox["1", "2"]]]} -->

A group read as input within a group:

```wl
WolframLanguageHeld["\\!\\(a \\!\\(x\\^2\\)\\)"]
```

<!-- => {HoldComplete[LinearBoxes[RowBox[{"a", LinearBoxes[SuperscriptBox["x", "2"]]}]]]} -->

## Properties and Relations

The boxes of a group are those the kernel's reader gives:

```wl
WolframLanguageHeld["\\(x\\_i\\^2 + \\@y\\/z\\)"] === {ToExpression["\\(x\\_i\\^2 + \\@y\\/z\\)", InputForm, HoldComplete]}
```

<!-- => True -->

[WolframLanguageHeldNext]() reads a statement of linear syntax the same way:

```wl
WolframLanguageHeldNext["a = 1\n\\!\\(x\\^2\\)", 7]
```

<!-- => {HoldComplete[LinearBoxes[SuperscriptBox["x", "2"]]], 17, <|"Warnings" -> {}|>} -->

## Possible Issues

A backslash and a percent sign after no script is no linear syntax; reading the group stops at it, its fourth character:

```wl
WolframLanguageHeld["\\(x\\%y\\)"][[1, 1, 1]]["Position"]
```

<!-- => 4 -->
