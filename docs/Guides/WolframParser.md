---
Template: Guide
Name: WolframParser
Title: Parsing in the Wolfram Language
Context: Wolfram`Parser`
Paclet: Wolfram/Parser
URI: Wolfram/Parser/guide/WolframParser
Description: A general, fast, composable parser library for the Wolfram Language - Parse* combinators around a single ParserCombinator wrapper, GrammarRules-compatible declarative grammars, FunctionCompile-backed local execution.
Keywords: [parser, parsing, grammar, combinator, ParserCombinator, GrammarRules, FunctionCompile, LaTeX, KaTeX, HTML, TPTP, DSL]
RelatedGuides: [StringManipulation]
RelatedTutorials: [ParserLandscape, DesignAndCompilationStrategy, ParsingGrammarRules, LaTeXMathParserImplementation, ParsingBNFGrammars, ParsingTPTP, ParserZoo, ParsingABC, MermaidDiagrams, ParsingWolframLanguage]
Links: ["[Parser combinator (Wikipedia)](https://en.wikipedia.org/wiki/Parser_combinator)", "[Parsing expression grammar (Wikipedia)](https://en.wikipedia.org/wiki/Parsing_expression_grammar)"]
---

## Abstract

<code>Wolfram\`Parser\`</code> is a Parsec-style parser combinator library: every parser is a [ParserCombinator]() value built from `Parse*` constructors, runnable directly via [Parse]() or compiled with [ParserCompile](). [GrammarRules]() declarations are lowered to the same combinators (no [CloudDeploy]() round-trip). [LaTeXMathParse]() is a working LaTeX-math parser built on the combinator core; [EBNFParse]() reads a BNF grammar file into a parser map.

## Functions

### Running a parser

- [Parse]() apply a parser to an input; returns its value or a [Failure]()
- [ParsePartial]() return `{result, leftover-suffix}` instead of requiring whole-input match
- [ParserCompile]() materialize the [FunctionCompile]()d form

### The wrapper

- [ParserCombinator]() the single computable head every parser is represented as
- [ParserCombinatorQ]() test whether an expression is a [ParserCombinator]()

### Terminals

- [ParseLiteral]() match an exact string
- [ParseCharacter]() match a single character against a character class
- [ParseSucceed]() always succeed with the given value, consuming nothing
- [ParseFail]() always fail with the given message
- [ParseRegex]() match the input against a regular expression

### Composition

- [ParseSequence]() each parser in order
- [ParseChoice]() the first that matches, PEG-ordered
- [ParseChoiceLongest]() every alternative, returning the longest match (POSIX-style)
- [ParseBetween]() open, then `p`, then close; the result is `p`'s
- [ParseSepBy]() zero or more `p` separated by `sep`
- [ParseSepBy1]() one or more `p` separated by `sep`
- [ParseChainLeft]() left-associative operator chain
- [ParseChainRight]() right-associative operator chain

### Repetition

- [ParseMany]() zero or more
- [ParseSome]() one or more
- [ParseOptional]() zero or one

### Lookahead / backtracking

- [ParseLookahead]() succeed iff `p` would match, consuming nothing
- [ParseNotFollowedBy]() succeed iff `p` would not match, consuming nothing
- [ParseTry]() backtrack on failure even after partial consumption
- [ParseCondition]() keep a parser's result only where a test holds for it
- [ParseScoped]() run a parser with a label in its scope
- [ParseScope]() the labels of the scoped parsers around, consuming nothing

### Action / recursion

- [ParseAction]() apply a function to a parser's result
- [ParseRecursive]() defer the lookup of a parser definition until parse time

### Diagnostics

- `Failure["ParseError", ...]` structured failure with `"Position"`, `"Expected"`, `"Found"` keys

### LaTeX math

- [LaTeXMathParse]() parse LaTeX math source into a tree of Wolfram boxes
- [LaTeXMathParser]() the reusable parser object that [LaTeXMathParse]() runs
- [LaTeXMathStyle]() restyle parsed math boxes into a Computer-Modern math font

### MathML and XML

- [MathMLBoxes]() the boxes of presentation or content MathML, as Wolfram 15 gives them
- [MathMLHeld]() the expression of MathML, held
- [MathMLExpression]() the expression of MathML, evaluated
- [MathMLImport]() an element of MathML text: boxes, expressions or symbolic XML
- [XMLRead]() read an XML document to symbolic XML
- [XMLGrammar]() the XML parser, built from its grammar
- [XMLEBNF]() the grammar of XML that [EBNFParse]() reads

### HTML

- [HTMLRead]() read an HTML document or fragment to symbolic XML
- [HTMLMetaCharset]() the character set that an HTML document's `meta` element names

### BNF & TPTP grammars

- [EBNFParse]() read a BNF grammar (a string or <code>[File]()[path]</code>) and return an <code>[Association]()[name -> [ParserCombinator]()]</code>
- [EBNFRules]() return the unlowered list of <code>EBNFRule[name, kind, body]</code> records
- [EBNFDeclarations]() return the declarations of a classic grammar, its lines that begin with `%`, by keyword
- [TPTPImport]() import TPTP theorem-prover formulas (FOF / CNF / THF) or an SZS derivation
- [TPTPExport]() render an SZS-output derivation back to TPTP text

### Mermaid diagrams

- [MermaidDiagram]() draw a Mermaid flowchart, sequence diagram, state diagram or class diagram as [Graphics]()
- [MermaidRead]() read a Mermaid diagram to plain data: its nodes, edges and groups
- [MermaidGraph]() the [Graph]() of a flowchart, a state diagram or a class diagram
- [MermaidEBNF]() the grammar of Mermaid diagrams that [EBNFParse]() reads

### Markdown

- [MarkdownParse]() parse a markdown document into a block AST (headings, lists, fences, prose)
- [MarkdownParser]() the reusable document-parser object behind [MarkdownParse]()
- [MarkdownInlineParse]() parse one paragraph's inline spans (emphasis, code, links, math)
- [MarkdownInlineParser]() the reusable inline-parser object behind [MarkdownInlineParse]()

### String patterns

- [StringPatternProgram]() the program of a string pattern or a regular expression, matched as Wolfram 15's String functions match it
- [StringPatternMatches]() the matches of programs in a string, in the modes of StringReplace, StringCases and StringPosition
- [StringPatternRecords]() the matches as packed records, for a host that binds the names itself
- [StringPatternMatcher]() the matcher of programs in a mode, made once, which [StringPatternRecords]() runs on each string
