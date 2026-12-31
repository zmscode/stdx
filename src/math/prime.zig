//! The prime number test behind `stdx.math.isPrime`.
//!
//! It is the Baillie-PSW test, which has two parts. The first is one round of the
//! Miller-Rabin test, which looks at powers of 2. The second is the extra strong
//! Lucas test, which looks at a sequence of numbers. No composite number below
//! 2^64 passes both, so the result is exact for each `u64`.
//!
//! The parts use Montgomery multiplication. It is a way to multiply modulo a
//! number without a division, which is slow for 128 bits.

const std = @import("std");
const assert = std.debug.assert;

/// Trial division by these removes most composite numbers at a low cost.
const small_primes = [_]u64{ 2, 3, 5, 7, 11, 13, 17, 19, 23, 29, 31, 37 };

/// Tests if a number is a prime number. The result is exact for each `u64`
/// (Baillie-PSW).
///
/// Returns `true` for a prime number, and `false` for 0, 1 and all other numbers.
///
/// ```zig
/// // A hash table works well with a prime size. Find the first one from 1000.
/// var size: u64 = 1000;
/// // Try each number until one is a prime. The result is 1009.
/// while (!stdx.math.isPrime(size)) size += 1;
/// std.debug.assert(size == 1009);
/// ```
pub fn isPrime(
    /// The number to test.
    value: u64,
) bool {
    if (value < 2) return false;
    inline for (small_primes) |prime| {
        if (value % prime == 0) return value == prime;
    }
    // A composite number without those factors is at least 41 * 41.
    if (value < 41 * 41) return true;

    const ring: Montgomery = .init(value);

    return passesBaseTwo(ring) and passesLucas(ring);
}

/// Numbers modulo an odd `modulus`, in Montgomery form: `x` is stored as
/// `x * 2^64 mod modulus`. Sums and differences work as usual in this form.
const Montgomery = struct {
    /// The odd number that each result is less than.
    modulus: u64,
    /// The number that gives 1 when it multiplies `modulus`, modulo 2^64.
    inverse: u64,
    /// The number 1 in Montgomery form.
    one: u64,
    /// 2^128 modulo `modulus`, which changes a number into Montgomery form.
    square: u64,

    /// Calculates the constants of a modulus. For 7, `one` is 2 and `square` is 4.
    ///
    /// Returns the constants. Stops the program if `modulus` is even or 1.
    fn init(
        /// An odd number larger than 1.
        modulus: u64,
    ) Montgomery {
        assert(modulus & 1 == 1 and modulus > 1);
        // Each step of Newton's method doubles the number of correct bits.
        var inverse = modulus;
        for (0..5) |_| inverse *%= 2 -% modulus *% inverse;
        const one = (0 -% modulus) % modulus;
        const square: u64 = @intCast(std.math.mulWide(u64, one, one) % modulus);

        return .{ .modulus = modulus, .inverse = inverse, .one = one, .square = square };
    }

    /// Multiplies two numbers in Montgomery form. With the modulus 7, the forms of
    /// 3 and 4 are 6 and 1, and their product is 3, the form of 12.
    ///
    /// Returns the product in Montgomery form.
    fn mul(
        /// The constants of the modulus.
        ring: Montgomery,
        /// The first factor, less than the modulus.
        a: u64,
        /// The second factor, less than the modulus.
        b: u64,
    ) u64 {
        const product = std.math.mulWide(u64, a, b);
        const factor = @as(u64, @truncate(product)) *% ring.inverse;
        // The low halves are equal, so only the high halves are subtracted.
        const high: u64 = @intCast(product >> 64);
        const correction: u64 = @intCast(std.math.mulWide(u64, factor, ring.modulus) >> 64);

        return ring.sub(high, correction);
    }

    /// Changes a number into Montgomery form. With the modulus 7, the form of 3 is 6.
    ///
    /// Returns the form.
    fn from(
        /// The constants of the modulus.
        ring: Montgomery,
        /// A number less than the modulus.
        value: u64,
    ) u64 {
        return ring.mul(value, ring.square);
    }

    /// Subtracts modulo the modulus. With the modulus 7, 2 minus 5 is 4.
    ///
    /// Returns the difference, which is less than the modulus.
    fn sub(
        /// The constants of the modulus.
        ring: Montgomery,
        /// A number less than the modulus.
        a: u64,
        /// The number to take away, less than the modulus.
        b: u64,
    ) u64 {
        return if (a >= b) a - b else a -% b +% ring.modulus;
    }
};

/// The Miller-Rabin round with base 2. It writes `modulus - 1` as `odd * 2^twos`.
/// Each prime passes. Some composite numbers pass too, such as 2047 (23 * 89).
///
/// Returns `false` when the number is certainly composite.
fn passesBaseTwo(
    /// The number to test, as a modulus.
    ring: Montgomery,
) bool {
    const twos: u6 = @intCast(@ctz(ring.modulus - 1));
    var exponent = (ring.modulus - 1) >> twos;
    const minus_one = ring.modulus - ring.one;

    var power = ring.from(2);
    var x = ring.one;
    while (exponent != 0) : (exponent >>= 1) {
        if (exponent & 1 != 0) x = ring.mul(x, power);
        power = ring.mul(power, power);
    }
    if (x == ring.one or x == minus_one) return true;

    for (1..twos) |_| {
        x = ring.mul(x, x);
        if (x == minus_one) return true;
    }

    return false;
}

/// The extra strong Lucas test. It follows the sequence `V` with `V(0) = 2`,
/// `V(1) = p` and `V(k + 1) = p * V(k) - V(k - 1)`, to the index `modulus + 1`.
/// Each prime passes. Some composite numbers pass too, such as 989 (23 * 43).
///
/// Returns `false` when the number is certainly composite.
fn passesLucas(
    /// The number to test, as a modulus.
    ring: Montgomery,
) bool {
    const p = lucasParameter(ring.modulus) orelse return false;
    // `modulus` is not a multiple of 3, so it is not the largest `u64`.
    const twos: u6 = @intCast(@ctz(ring.modulus + 1));
    const odd = (ring.modulus + 1) >> twos;
    const two = ring.from(2);
    const p_form = ring.from(p);

    // `low` is V(k) and `high` is V(k + 1). Each bit of `odd` doubles `k`.
    var low = two;
    var high = p_form;
    var bit: u64 = @as(u64, 1) << std.math.log2_int(u64, odd);
    while (bit != 0) : (bit >>= 1) {
        const middle = ring.sub(ring.mul(low, high), p_form);
        if (odd & bit != 0) {
            high = ring.sub(ring.mul(high, high), two);
            low = middle;
        } else {
            low = ring.sub(ring.mul(low, low), two);
            high = middle;
        }
    }

    const plus_or_minus_two = low == two or low == ring.sub(0, two);
    // `2 * V(k + 1) == p * V(k)` shows that the other sequence, `U(k)`, is 0.
    const doubled = ring.sub(high, ring.sub(0, high));
    if (plus_or_minus_two and doubled == ring.mul(p_form, low)) return true;

    for (1..twos) |_| {
        if (low == 0) return true;
        low = ring.sub(ring.mul(low, low), two);
    }

    return false;
}

/// Finds the first `p` from 3 for which the Jacobi symbol of `p * p - 4` is -1.
/// The Lucas test needs such a `p`. For 7 it is 3.
///
/// Returns `p`, or `null` when the search shows that `value` is composite.
fn lucasParameter(
    /// An odd number with no factor below 41.
    value: u64,
) ?u64 {
    var p: u64 = 3;
    while (p < 10_000) : (p += 1) {
        const symbol = jacobi(p * p - 4, value);
        if (symbol == -1) return p;
        // The two share a factor, which is smaller than `value`.
        if (symbol == 0 and value > p + 2) return null;
        // No `p` works for a square, so stop the search for one.
        if (p == 40) {
            const root: u64 = std.math.sqrt(value);
            if (root * root == value) return null;
        }
    }
    unreachable; // A number that is not a square has a small `p`.
}

/// The Jacobi symbol of `top` over `bottom`. It tells something about whether
/// `top` is a square modulo `bottom`: -1 shows that it is not. For 5 over 7 it
/// is -1, because no square gives 5 modulo 7.
///
/// Returns 1 or -1, or 0 when the two numbers share a factor.
fn jacobi(
    /// Any number.
    top: u64,
    /// An odd number.
    bottom: u64,
) i2 {
    var a = top % bottom;
    var n = bottom;
    var sign: i2 = 1;
    while (a != 0) {
        const twos: u6 = @intCast(@ctz(a));
        a >>= twos;
        const n_mod_8 = n & 7;
        if (twos & 1 != 0 and (n_mod_8 == 3 or n_mod_8 == 5)) sign = -sign;
        // Swap the two, by the law of quadratic reciprocity.
        if (a & 3 == 3 and n & 3 == 3) sign = -sign;
        const rest = n % a;
        n = a;
        a = rest;
    }

    return if (n == 1) sign else 0;
}
