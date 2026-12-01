### About

Zig bindings of [md4c](https://github.com/mity/md4c) Markdown parser.

- Zig version - 0.17.1
- `md4c` version - 0.6.0
- `md4c-html` isn't supported

### Installation

1. `zig fetch --save https://github.com/a-marigold/md4z/archive/refs/tags/v0.1.0.tar.gz`
2. ```zig
   // `build.zig`
   const md4z = b.dependency("md4z", .{ .target = target, .optimize = optimize });
   const md4z_mod = md4z.module("md4z");
   ```
 
### Usage

#### Parser flags

`Flags` is a `packed struct` with `bool` bits that specify
features and extensions of Markdown to support.

`Flags.dialect_commonmark` and `Flags.dialect_github` can also be used as flags.

#### Visitor

`Visitor` is a namespace (`struct`, `enum`, `union`, `opaque`) with the 5 `pub fn` callbacks:
1. `enterBlock`, `leaveBlock`, `enterSpan`, `leaveSpan` receive:
   - `*Visitor`.
   - Block or span - `anytype`.
     Types of blocks and spans are in `block` and `span` namespaces.
2. `text` receives:
   - `*Visitor`.
   - `text_type` enum (e.g `normal` or `code`).
   - `data` - **non**-null-terminated slice of text.

Callbacks may or may not return errors:
- In generic callbacks, error types cannot be inferred (`!void`) and must be explicitly defined (`Error!void`).
  Otherwise, zig hides the callback return type, but it's
  needed for `parse` function to create `CallbackError` set.
- When a callback returns an error, `parse` stops and returns that error.

See the [`Parser` doctest](https://github.com/a-marigold/md4z/blob/main/src/parser.zig) for example of use.

#### Blocks and Spans
`blocks` and `spans` are namespaces with types of markdown elements.

Elements that don't have additional info are empty `struct {}` 
(to create an unique type which works in `switch` prongs).

Elements with additional info have `detail` field, which is a raw `md4c` pointer to the info struct. 
For a higher level abstraction, `promote` function of the element can be used, which converts the raw `detail` to a zig struct.
