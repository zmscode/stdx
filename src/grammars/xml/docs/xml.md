# stdx.grammars.xml

XML, as far as SVG and most data files use it, to read and to write.

## When to use it

- You read SVG, a configuration or a data file that is XML.
- You write XML, and want its text escaped for you.
- You want the line and the column of a wrong part.

The module is not a full XML processor. Read [Limits](#limits) first.

## What is in it

### Read

- `Reader`: one event at a time, with no allocation.
- `Element`, `Attributes` and `Attribute`: a start tag and its attributes.
- `decode` and `decodeAlloc`: the text that a part of the file stands for.
- `Decoding` and `DecodeError`: where the text is, and why it cannot be decoded.

#### The whole tree

- `Document`: each node in a `stdx.syntax.Tree`, and the attributes in one list.
  `write` gives it to a `Writer`.

### Write

- `Writer`: elements, attributes, text, CDATA and comments, as you go.
- `Writer.Buffers`, `Writer.Options` and `Writer.Open`: your memory and the
  indent.
- `Writer.Error`: why the writer refused a call.

## Defaults

- `Document.Options`: at most 1,048,576 nodes, a depth of 256 and 256 attributes
  for each element.
- `Reader.Options.diagnostic`: `null`, so the caller gets no place of an error.
- `Reader.Options.attributes_max`: 256 for each element. It is 1024 at most.
- The largest depth is the length of `Reader.Buffers.open`, which you give.
- `Writer.Options.indent`: 0, which adds no line ends and no spaces.

## Behaviour

- `Document` allocates. It points into your input, so keep the input.
- `Document.write` keeps elements, attributes, text, CDATA parts and comments. It
  does not keep the spaces inside tags, the type of the quotes, the XML
  declaration, processing instructions or a `<!DOCTYPE>`.
- The reader does not allocate. Each name and text that it gives is a part of your
  input. Keep the input.
- Text and values are as they are in the file. Decode them when you need the text
  that they stand for.
- A tag such as `<a/>` gives `element_start` and then `element_end`.
- The reader gives the blanks between two tags inside the root as text.
- It gives comments, also outside the root.
- It skips the XML declaration, processing instructions and `<!DOCTYPE>`.
- The first call of `next` checks the UTF-8 and the characters of the whole text.
- Do not call `next` again after an error.
- A `\r\n` and a lone `\r` decode to `\n`. In a value of an attribute, each line end
  and tab decodes to a space.
- `decodeAlloc` gives your input back when nothing changes. Use an arena.
- The writer does not allocate. It keeps the names that you give until their
  element ends, so keep them.
- The writer checks each input before it writes. A refused call writes nothing.
- The writer escapes the text and the values. Give it plain text.
- With an indent, an element with text gets no line ends, because they would
  change the text. Write the text before the first child.
- The writer does not flush.
- The module keeps no state outside a reader or a writer.

## Design

The reader gives events from a slice, and the caller gives the memory for the open
names. Thus a text that a stranger wrote cannot use more memory than you permit.

It does not expand the entities that a `<!DOCTYPE>` declares. This prevents the
attacks in which a short file grows to gigabytes.

A diagnostic holds no text of the input.

The writer streams, so a large document needs no memory for its tree.

## Limits

- You cannot change a parsed `Document`.
- UTF-8 only.
- The reader does not resolve namespaces. `xlink:href` is a name like any other.
- It does not compare a document with a schema or a DTD.
- It knows the five entities of XML and numbers. A file with its own entities gives
  `error.UnknownEntity`. Some drawing programs write such files.
- It accepts each character that is not ASCII in a name. XML refuses some of them.
- It does not read the inside of a `<!DOCTYPE>`, and accepts some wrong ones.
- A reader refuses more than 256 attributes of one element, unless you permit
  more. The writer permits as many as your buffer holds.
