### About

Zig bindings of [md4c](https://github.com/mity/md4c) Markdown parser.

- Zig version - 0.17.1
- `md4c` version - 0.6.0
- `md4c-html` isn't supported

### Installation

1. `zig fetch --save https://github.com/a-marigold/md4z`
2. ```zig
   // `build.zig`
   const md4z = b.dependency("md4z", .{ .target = target, .optimize = optimize });
   const md4z_mod = md4z.module("md4z");
   ```
 
### Usage

The main API of this library:
1. `Parser(comptime Visitor: type)`.
2. `Parser(Visitor).init(visitor: *Visitor, flags: Flags)`.
3. `Parser(Visitor).parse(input: []const u8)`.

#### Parser flags

`Flags` is a `packed struct` with `bool` bits that specify
features and extensions of Markdown to support.

`Flags.dialect_commonmark` and `Flags.dialect_github` can also be used as flags.

#### Visitor

`Visitor` is a namespace (`struct`, `enum`, `union`, `opaque`).

`Visitor` can have any fields, any declarations,
but it must have all the 5 callbacks as `pub fn`.

Parameters of callbacks: 
- A mutable pointer to the visitor.
- `enterBlock`, `leaveBlock`, `enterSpan` and `leaveSpan` also receive:

  `block` or `span` - `anytype` of the block or span info struct. 
- `text` also receives:
  1. `text_type` - enum of kind of the text (`normal`, `code`, etc).
  2. `data` - **non**-null-terminated slice of the text.

Callbacks may or may not return errors. 
If a callback returns an error, `parse` stops and returns that error.

See the [`Parser` doctest](https://github.com/a-marigold/md4z/blob/main/src/parser.zig) for example of use.
