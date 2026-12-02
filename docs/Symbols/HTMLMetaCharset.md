---
Template: Symbol
Name: HTMLMetaCharset
Context: Wolfram`Parser`Languages`HTML`
ContextPath: [Wolfram`Parser`]
Paclet: Wolfram/Parser
URI: Wolfram/Parser/ref/HTMLMetaCharset
Keywords: [HTML, parse, XML, charset]
SeeAlso: [HTMLRead, XMLRead, Import]
RelatedGuides: [WolframParser]
---

## Usage

- `HTMLMetaCharset[text]` gives the first charset named by a `meta` declaration, or `None` if there is no declaration.

## Details & Options

- Pass the document's initial bytes as ASCII-compatible text with one character per byte. The prescan uses at most the first 1024 characters.
- Both the `charset` attribute and the `http-equiv="content-type"` form are supported. The result is a lowercase string.
- The prescan skips declarations inside comments and raw-text elements.

## Basic Examples

```wl
HTMLMetaCharset["<!-- <meta charset=unknown> --><meta charset=UTF-8>"]
```
