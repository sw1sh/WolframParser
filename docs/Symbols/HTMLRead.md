---
Template: Symbol
Name: HTMLRead
Context: Wolfram`Parser`Languages`HTML`
ContextPath: [Wolfram`Parser`]
Paclet: Wolfram/Parser
URI: Wolfram/Parser/ref/HTMLRead
Keywords: [HTML, parse, XML, charset]
SeeAlso: [HTMLMetaCharset, XMLRead, Import]
RelatedGuides: [WolframParser]
---

## Usage

- `HTMLRead[text]` reads HTML text as an `XMLObject["Document"]`.

## Details & Options

- The document contains a prolog, an `XMLElement` root and an epilog. Element children include text strings and nested elements. Attributes are rules.
- The parser handles void elements, common implied end tags, invalid nesting, and quoted, unquoted and valueless attributes. It preserves text whitespace and normalizes line endings to line feeds.
- The symbolic XML follows Wolfram Language HTML import conventions. Raw text and character references follow the [HTML syntax](https://html.spec.whatwg.org/multipage/parsing.html). The tree builder covers common document structures and fragments.
- `"PreserveComments" -> True` retains HTML comments as `XMLObject["Comment"]`. `"PreserveDoctype" -> True` retains the document type as `XMLObject["Doctype"]`. Both options default to `False`.

## Basic Examples

Find the article in an HTML fragment.

```wl
doc = HTMLRead["<main><article class=day-desc><h2>Day 1</h2><p>An example.</article></main>"];
Cases[doc, XMLElement["article", {"class" -> "day-desc"}, children_] :> children, Infinity]
```
