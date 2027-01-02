//! A set of byte values, for a test of one byte.

const ByteSet = @This();

/// `true` at the index of each byte of the set.
table: [256]bool,

/// Makes a set of the bytes of a text. Their order does not matter, and a byte can
/// be in the text two times.
///
/// ```zig
/// const blanks: stdx.syntax.ByteSet = .init(" \t");
/// ```
///
/// Returns the set.
pub fn init(
    /// The bytes. An empty text makes an empty set.
    bytes: []const u8,
) ByteSet {
    var set: ByteSet = .{ .table = @splat(false) };
    for (bytes) |byte| set.table[byte] = true;

    return set;
}

/// Makes a set of the bytes from `first` to `last`, with both.
///
/// ```zig
/// const digits: stdx.syntax.ByteSet = .range('0', '9');
/// ```
///
/// Returns the set. It is empty when `first` is larger than `last`.
pub fn range(
    /// The smallest byte of the set.
    first: u8,
    /// The largest byte of the set.
    last: u8,
) ByteSet {
    // A chain of sets at `comptime` passes the default limit of the compiler.
    @setEvalBranchQuota(100_000);
    var set: ByteSet = .{ .table = @splat(false) };
    for (&set.table, 0..) |*member, byte| member.* = byte >= first and byte <= last;

    return set;
}

/// Makes a set of the bytes that are in one of two sets.
///
/// ```zig
/// const ByteSet = stdx.syntax.ByteSet;
/// const letters: ByteSet = ByteSet.range('a', 'z').join(.range('A', 'Z'));
/// ```
///
/// Returns the set.
pub fn join(
    /// One set.
    set: ByteSet,
    /// The other set.
    other: ByteSet,
) ByteSet {
    @setEvalBranchQuota(100_000);
    var joined = set;
    for (&joined.table, other.table) |*member, also| member.* = member.* or also;

    return joined;
}

/// Tells if a byte is in the set.
///
/// ```zig
/// const is_blank = blanks.has(' '); // true
/// ```
///
/// Returns `true` when the byte is in the set.
pub fn has(
    /// The set.
    set: ByteSet,
    /// The byte to test.
    byte: u8,
) bool {
    return set.table[byte];
}
