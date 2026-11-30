const std = @import("std");
const Io = std.Io;
const fmt = std.fmt;
const math = std.math;
const testing = std.testing;
const md4c = @import("md4c");
const types = @import("types.zig");
const blocks = types.blocks;
const spans = types.spans;

/// `Visitor` is a namespace (`struct`, `enum`, `union`, `opaque`) with the 5 `pub fn` callbacks.
///
/// 1. `enterBlock`, `leaveBlock`, `enterSpan`, `leaveSpan` receive:
///    - A mutable pointer to the visitor.
///    - Block or span - `anytype`.
///      Types of blocks and spans are in `block` and `span` namespaces.
/// 2. `text` receives:
///    - A mutable pointer to the visitor.
///    - `TextType` (e.g `normal` or `code`).
///    - `data` - **non**-null-terminated slice of text.
///
/// Callbacks may or may not return errors:
/// - Error types cannot be inferred (`!void`) and must be explicitly defined (`Error!void`).
///   Otherwise, zig hides the callback return type, but it's
///   needed for `parse` function to create `CallbackError` set.
/// - When callback returns an error, `parse` stops and returns that error.
///
/// See the doctest of `Parser` for example of use.
pub fn Parser(comptime Visitor: type) type {
    return struct {
        inner: md4c.MD_PARSER,

        /// `Flags.dialect_commonmark` and `Flags.dialect_github` can be used as `flags`.
        pub fn init(flags: Flags) @This() {
            return .{
                .inner = .{
                    .enter_block = enterBlock,
                    .leave_block = leaveBlock,
                    .enter_span = enterSpan,
                    .leave_span = leaveSpan,
                    .text = text,

                    .flags = @backingInt(flags),

                    // Reserved and must be set to zero
                    .abi_version = 0,

                    .debug_log = null,
                    .syntax = null,
                },
            };
        }

        /// Parses Markdown of `input` and the calls the visitor callbacks.
        ///
        /// Returns `ParseError.InputTooLong` if `input.len` doesn't fit in `u32`.
        ///
        /// If a visitor callback returns an error (`CallbackError`),
        /// returns that error and stops parsing completely.
        ///
        /// If the `md4c` parser fails, `ParseError.ParseFailed` is returned.
        pub fn parse(self: *const @This(), visitor: *Visitor, input: []const u8) (ParseError || CallbackError(Visitor))!void {
            if (input.len > math.maxInt(md4c.MD_SIZE)) return ParseError.InputTooLong;
            const input_size: md4c.MD_SIZE = @intCast(input.len);

            const errno = md4c.md_parse(input.ptr, input_size, &self.inner, visitor);

            switch (errno) {
                0 => {},
                -1 => return ParseError.ParseFail,
                else => {
                    const AnyErrorInt = @Int(.unsigned, @bitSizeOf(anyerror));
                    const err = @errorFromInt(@as(AnyErrorInt, @intCast(errno)));
                    return @errorCast(err);
                },
            }
        }

        fn enterBlock(block_type: md4c.MD_BLOCKTYPE, detail: ?*anyopaque, userdata: ?*anyopaque) callconv(.c) c_int {
            return callBlock("enterBlock", block_type, detail, userdata);
        }
        fn leaveBlock(block_type: md4c.MD_BLOCKTYPE, detail: ?*anyopaque, userdata: ?*anyopaque) callconv(.c) c_int {
            return callBlock("leaveBlock", block_type, detail, userdata);
        }

        fn enterSpan(span_type: md4c.MD_SPANTYPE, detail: ?*anyopaque, userdata: ?*anyopaque) callconv(.c) c_int {
            return callSpan("enterSpan", span_type, detail, userdata);
        }
        fn leaveSpan(span_type: md4c.MD_SPANTYPE, detail: ?*anyopaque, userdata: ?*anyopaque) callconv(.c) c_int {
            return callSpan("leaveSpan", span_type, detail, userdata);
        }

        fn text(text_type: md4c.MD_TEXTTYPE, data: [*c]const md4c.MD_CHAR, size: md4c.MD_SIZE, userdata: ?*anyopaque) callconv(.c) c_int {
            const visitor: *Visitor = @ptrCast(@alignCast(userdata));

            const text_tag: types.TextType = @fromBackingInt(text_type);
            return callVisitor("text", .{ visitor, text_tag, data[0..size] });
        }

        fn callBlock(
            comptime callback_name: []const u8,
            block_type: md4c.MD_BLOCKTYPE,
            detail: ?*anyopaque,
            userdata: ?*anyopaque,
        ) c_int {
            const visitor: *Visitor = @ptrCast(@alignCast(userdata));

            const block_tag: types.BlockType = @fromBackingInt(block_type);
            return switch (block_tag) {
                inline else => |tag| callVisitor(callback_name, .{ visitor, types.blockFromType(tag, detail) }),
            };
        }

        fn callSpan(
            comptime callback_name: []const u8,
            span_type: md4c.MD_SPANTYPE,
            detail: ?*anyopaque,
            userdata: ?*anyopaque,
        ) c_int {
            const visitor: *Visitor = @ptrCast(@alignCast(userdata));

            const span_tag: types.SpanType = @fromBackingInt(span_type);
            return switch (span_tag) {
                inline else => |tag| callVisitor(callback_name, .{ visitor, types.spanFromType(tag, detail) }),
            };
        }

        /// Returns an errno that can be returned from a raw `md4c` callback.
        fn callVisitor(comptime callback_name: []const u8, args: anytype) c_int {
            const result = @call(.auto, @field(Visitor, callback_name), args);

            if (@typeInfo(@TypeOf(result)) == .error_union)
                result catch |err| return @intFromError(err);

            return 0;
        }
    };
}

/// All errors from `Visitor` callbacks.
pub fn CallbackError(comptime Visitor: type) type {
    var Error: type = error{};

    // Do || (merge) with all errors from callbacks
    for (.{ "enterBlock", "leaveBlock", "enterSpan", "leaveSpan", "text" }) |decl_name| {
        if (!@hasDecl(Visitor, decl_name))
            @compileError("`Visitor` must have " ++ decl_name ++ " callback");

        const callback = @field(Visitor, decl_name);
        const callback_info = @typeInfo(@TypeOf(callback)).@"fn";

        const CallbackReturnType = callback_info.return_type orelse
            @compileError(decl_name ++ " callback cannot have a generic return type");

        switch (@typeInfo(CallbackReturnType)) {
            .error_union => |info| Error = Error || info.error_set,
            else => {},
        }
    }

    return Error;
}

/// `parse` function error.
pub const ParseError = error{
    /// General error in `md4c` parser.
    ParseFail,

    /// Markdown input in `md4c` must fit `u32`.
    InputTooLong,
};

pub const Flags = packed struct(u32) {
    /// In MD_TEXT_NORMAL, collapse non-trivial whitespace into single ' '
    collapse_whitespace: bool = false,

    /// Do not require space in ATX headers ( ###header )
    permissive_atx_headers: bool = false,

    /// Recognize URLs as autolinks even without '<', '>'
    permissive_url_autolinks: bool = false,

    /// Recognize e-mails as autolinks even without '<', '>' and 'mailto:'
    permissive_email_autolinks: bool = false,

    /// Disable indented code blocks. (Only fenced code works.)
    no_indented_code_blocks: bool = false,

    /// Disable raw HTML blocks.
    no_html_blocks: bool = false,

    /// Disable raw HTML (inline).
    no_html_spans: bool = false,

    /// Enable tables extension.
    tables: bool = false,

    /// Enable strikethrough extension.
    strike_through: bool = false,

    /// Enable WWW autolinks (even without any scheme prefix, if they begin with 'www.')
    permissive_www_autolinks: bool = false,

    /// Enable task list extension.
    tasklists: bool = false,

    /// Enable $ and $$ containing LaTeX equations.
    latex_math_spans: bool = false,

    /// Enable wiki links extension.
    wikilinks: bool = false,

    /// Enable underline extension (and disables '_' for normal emphasis).
    underline: bool = false,

    /// Force all soft breaks to act as hard breaks.
    hard_soft_breaks: bool = false,

    /// Enable ||hidden text|| spoiler spans.
    spoilers: bool = false,

    /// Enable ^superscript^ spans.
    superscripts: bool = false,

    /// Enable ~subscript~ spans.
    subscripts: bool = false,

    /// Enable admonitions extension.
    admonitions: bool = false,

    /// Enable [^label] footnote references.
    footnotes: bool = false,

    /// Enable ==highlight== spans.
    highlight: bool = false,

    /// Report blank line runs as MD_BLOCK_BLANK.
    preserve_blank_lines: bool = false,

    /// Enable insert extension.
    insert: bool = false,

    _: u9 = 0,

    pub const dialect_commonmark: @This() = @fromBackingInt(md4c.MD_DIALECT_COMMONMARK);
    pub const dialect_github: @This() = @fromBackingInt(md4c.MD_DIALECT_GITHUB);
};

test Parser {
    // Renders Markdown in pseudo-HTML
    const Visitor = struct {
        writer: *Io.Writer,

        pub fn enterBlock(self: *@This(), block: anytype) (error{Unsupported} || Io.Writer.Error)!void {
            const writer = self.writer;

            switch (@TypeOf(block)) {
                blocks.Doc => {},
                blocks.Quote => try writer.writeAll("<blockquote>"),
                blocks.UnorderedList => {
                    const list = block.promote();

                    try writer.print("<ul marker='{c}'", .{@backingInt(list.marker)});

                    switch (list.is_tight) {
                        false => try writer.writeAll(" loose"),
                        true => try writer.writeAll(" tight"),
                    }
                    try writer.writeByte('>');

                    try writer.writeByte('\n');
                },
                blocks.OrderedList => {
                    const list = block.promote();

                    try writer.print("<ol start='{d}'", .{list.start});

                    switch (list.is_tight) {
                        false => try writer.writeAll(" loose"),
                        true => try writer.writeAll(" tight"),
                    }
                    try writer.writeByte('>');

                    try writer.writeByte('\n');
                },
                blocks.ListItem => {
                    const item = block.promote();

                    switch (item) {
                        .item => try writer.writeAll("<li>"),
                        .task => |task| switch (task.marker) {
                            .@" " => try writer.writeAll("<li task unchecked>"),
                            else => try writer.writeAll("<li task checked>"),
                        },
                    }
                },
                blocks.HorizontalRule => try writer.writeAll("<hr>\n"),
                blocks.Heading => {
                    const heading = block.promote();

                    switch (heading.level) {
                        inline 1...6 => |level| {
                            const h_tag = comptime fmt.comptimePrint("<h{d}>", .{level});
                            try writer.writeAll(h_tag);
                        },
                        else => unreachable,
                    }
                },
                blocks.CodeBlock => try writer.writeAll("<pre><code>"),
                blocks.Html => {},
                blocks.Paragraph => try writer.writeAll("<p>"),

                blocks.Table => try writer.writeAll("<table>"),
                blocks.TableHead => try writer.writeAll("<thead>\n"),
                blocks.TableBody => try writer.writeAll("<tbody>\n"),
                blocks.TableRow => try writer.writeAll("<tr>\n"),
                blocks.TableHeadCell => try writer.writeAll("<th>"),
                blocks.TableCell => try writer.writeAll("<td>"),

                // Footnotes are too hard to implement here
                blocks.FootnoteDeclSection, blocks.FootnoteDecl => return error.Unsupported,

                blocks.Admonition => {
                    const admonition = block.promote();
                    const admonition_type = admonition.type.promote().?;

                    try writer.print("<admonition {s}>", .{admonition_type.data});
                },
                blocks.BlankLine => return error.Unsupported,

                else => comptime unreachable,
            }
        }
        pub fn leaveBlock(self: *@This(), block: anytype) Io.Writer.Error!void {
            const writer = self.writer;

            switch (@TypeOf(block)) {
                blocks.Doc => {},
                blocks.Quote => try writer.writeAll("</blockquote>\n"),
                blocks.UnorderedList => try writer.writeAll("</ul>\n"),
                blocks.OrderedList => try writer.writeAll("</ol>\n"),
                blocks.ListItem => try writer.writeAll("</li>\n"),
                blocks.HorizontalRule => {},
                blocks.Heading => {
                    const heading = block.promote();

                    switch (heading.level) {
                        inline 1...6 => |level| {
                            const h_tag = comptime fmt.comptimePrint("</h{d}>\n", .{level});
                            try writer.writeAll(h_tag);
                        },
                        else => unreachable,
                    }
                },
                blocks.CodeBlock => try writer.writeAll("</code></pre>\n"),
                blocks.Html => {},
                blocks.Paragraph => try writer.writeAll("</p>\n"),

                blocks.Table => try writer.writeAll("</table>\n"),
                blocks.TableHead => try writer.writeAll("</thead>"),
                blocks.TableBody => try writer.writeAll("</tbody>"),
                blocks.TableRow => try writer.writeAll("</tr>\n"),
                blocks.TableHeadCell => try writer.writeAll("</th>\n"),
                blocks.TableCell => try writer.writeAll("</td>\n"),

                // Footnotes are too hard to implement here
                blocks.FootnoteDeclSection, blocks.FootnoteDecl => {},

                blocks.Admonition => try writer.writeAll("</admonition>"),
                blocks.BlankLine => {},

                else => comptime unreachable,
            }
        }

        pub fn enterSpan(self: *@This(), span: anytype) (error{Unsupported} || Io.Writer.Error)!void {
            const writer = self.writer;

            switch (@TypeOf(span)) {
                spans.Emphasis => try writer.writeAll("<em>"),
                spans.Strong => try writer.writeAll("<strong>"),
                spans.Link => {
                    const link = span.promote();
                    const href = link.href.promote().?;

                    try writer.print("<a href='{s}'", .{href.data});

                    if (link.title.promote()) |title|
                        try writer.print(" title='{s}'", .{title.data});

                    try writer.writeByte('>');
                },
                spans.Img => {
                    const img = span.promote();
                    const src = img.src.promote().?;

                    try writer.print("<img src='{s}'", .{src.data});

                    if (img.title.promote()) |title|
                        try writer.print(" title='{s}'", .{title.data});

                    try writer.writeByte('>');
                },
                spans.Code => try writer.writeAll("<code>"),
                spans.Strikethrough => try writer.writeAll("<del>"),

                // Footnotes are too hard to implement here
                spans.FootnoteRef => return error.Unsupported,

                spans.Insert,
                spans.LatexMath,
                spans.LatexMathDisplay,
                spans.WikiLink,
                spans.Underline,
                spans.Spoiler,
                spans.Superscript,
                spans.Subscript,
                spans.Mark,
                => return error.Unsupported,

                else => comptime unreachable,
            }
        }
        pub fn leaveSpan(self: *@This(), span: anytype) Io.Writer.Error!void {
            const writer = self.writer;

            switch (@TypeOf(span)) {
                spans.Emphasis => try writer.writeAll("</em>"),
                spans.Strong => try writer.writeAll("</strong>"),
                spans.Link => try writer.writeAll("</a>"),
                spans.Img => {},
                spans.Code => try writer.writeAll("</code>"),

                spans.Strikethrough => try writer.writeAll("</del>"),

                // Footnotes are too hard to implement here
                spans.FootnoteRef => {},

                spans.Insert,
                spans.LatexMath,
                spans.LatexMathDisplay,
                spans.WikiLink,
                spans.Underline,
                spans.Spoiler,
                spans.Superscript,
                spans.Subscript,
                spans.Mark,
                => {},

                else => comptime unreachable,
            }
        }

        pub fn text(self: *@This(), text_type: types.TextType, data: []const u8) !void {
            const writer = self.writer;
            switch (text_type) {
                .normal, .entity, .code, .html => try writer.writeAll(data),
                .soft_line_break => try writer.writeByte('\n'),
                .hard_line_break => try writer.writeAll("<br>"),
                else => return error.Unsupported,
            }
        }
    };

    const parser: Parser(Visitor) = .init(.dialect_github);

    const input = @embedFile("tests/example.md");
    const expected = @embedFile("tests/example.html");

    var writer_buffer: [expected.len * 2]u8 = undefined;
    var writer: Io.Writer = .fixed(&writer_buffer);

    var visitor: Visitor = .{ .writer = &writer };
    try parser.parse(&visitor, input);

    try testing.expectEqualStrings(expected, writer.buffered());
}

test "`parse` returns errors from callbacks" {
    const BlockError = error{SomeBlockFail};
    const SpanError = error{SomeSpanFail};
    const TextError = error{SomeTextFail};

    const Visitor = struct {
        enter_block_return_value: BlockError!void,
        leave_block_return_value: BlockError!void,
        enter_span_return_value: SpanError!void,
        leave_span_return_value: SpanError!void,
        text_return_value: TextError!void,

        pub fn enterBlock(self: *@This(), _: anytype) BlockError!void {
            return self.enter_block_return_value;
        }
        pub fn leaveBlock(self: *@This(), _: anytype) BlockError!void {
            return self.leave_block_return_value;
        }

        pub fn enterSpan(self: *@This(), _: anytype) SpanError!void {
            return self.enter_span_return_value;
        }
        pub fn leaveSpan(self: *@This(), _: anytype) SpanError!void {
            return self.leave_span_return_value;
        }

        pub fn text(self: *@This(), _: types.TextType, _: []const u8) TextError!void {
            return self.text_return_value;
        }
    };

    const ParserType = Parser(Visitor);
    const ParseReturnType = @typeInfo(@TypeOf(ParserType.parse)).@"fn".return_type.?;
    const ParseReturnTypeError = @typeInfo(ParseReturnType).error_union.error_set;

    try testing.expectEqual(ParseReturnTypeError, ParseError || BlockError || SpanError || TextError);

    var parser: ParserType = .init(.{});

    const cases = .{
        .{ .field_name = "enter_block_return_value", .err = BlockError.SomeBlockFail },
        .{ .field_name = "leave_block_return_value", .err = BlockError.SomeBlockFail },
        .{ .field_name = "enter_span_return_value", .err = SpanError.SomeSpanFail },
        .{ .field_name = "leave_span_return_value", .err = SpanError.SomeSpanFail },
        .{ .field_name = "text_return_value", .err = TextError.SomeTextFail },
    };

    inline for (cases) |case| {
        var visitor: Visitor = .{
            .enter_block_return_value = {},
            .leave_block_return_value = {},
            .enter_span_return_value = {},
            .leave_span_return_value = {},
            .text_return_value = {},
        };
        @field(visitor, case.field_name) = case.err;

        const result = parser.parse(&visitor,
            \\# **Hello**
            \\> Quote
        );

        try testing.expectError(case.err, result);
    }
}
