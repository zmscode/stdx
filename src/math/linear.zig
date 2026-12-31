//! Small matrices, vectors and quaternions for graphics and geometry.
//!
//! Use it for transforms and rotations. A vector is a `@Vector`, so the operators
//! `+ - * /` work on it.
//!
//! The main declarations:
//! - `Matrix`: a matrix with a size that is known at compile time.
//! - `dot`, `cross`, `length`, `normalize`: operations on vectors.
//! - `Quaternion`: a rotation in 3D.
//!
//! ```zig
//! const Mat2 = stdx.math.Matrix(f32, 2, 2);
//! const turn: Mat2 = .fromRows(.{ .{ 0, -1 }, .{ 1, 0 } });
//! const point = turn.apply(.{ 1, 0 }); // .{ 0, 1 }
//! ```
//!
//! Vectors are `@Vector`, not a new type. Zig has no operator overloading, so a
//! new type would replace `a + b` with a method call.
//!
//! Limits: each value is a plain value with no allocator. There are no large
//! matrices with a size that is known only at run time. They need cache blocks and
//! threads. A library such as Accelerate or OpenBLAS is probably faster, but
//! `stdx` depends only on `std`.

const std = @import("std");
const assert = std.debug.assert;

/// Makes a matrix type of floats. The rows are stored one after the other. The
/// compiler rejects sizes that do not agree.
///
/// Returns the type.
pub fn Matrix(
    /// A float type.
    comptime T: type,
    /// The number of rows. It must not be 0.
    comptime rows: usize,
    /// The number of columns. It must not be 0.
    comptime columns: usize,
) type {
    comptime assert(@typeInfo(T) == .float and rows > 0 and columns > 0);

    return struct {
        const Self = @This();

        /// The type of one row.
        pub const Row = @Vector(columns, T);
        /// The type of one column.
        pub const Column = @Vector(rows, T);
        /// The number of rows.
        pub const row_count = rows;
        /// The number of columns.
        pub const column_count = columns;

        /// The rows.
        data: [rows]Row,

        /// The matrix in which all values are 0.
        pub const zero: Self = .{ .data = @splat(@splat(0)) };

        /// Makes a matrix from arrays, row by row. Returns the matrix.
        pub fn fromRows(
            /// The values. The first index is the row.
            values: [rows][columns]T,
        ) Self {
            var result: Self = undefined;
            for (&result.data, values) |*row, value| row.* = value;

            return result;
        }

        test fromRows {
            const m: Matrix(f32, 1, 2) = .fromRows(.{.{ 7, 8 }});
            try std.testing.expectEqual(@Vector(2, f32){ 7, 8 }, m.data[0]);
        }

        /// Returns the identity matrix, which does not change a vector. Only for a square
        /// matrix.
        pub fn identity() Self {
            comptime assert(rows == columns);

            var result = zero;
            inline for (0..rows) |index| result.data[index][index] = 1;

            return result;
        }

        test identity {
            const one: Matrix(f32, 2, 2) = .identity();
            try std.testing.expectEqual(@Vector(2, f32){ 5, 6 }, one.apply(.{ 5, 6 }));
        }

        /// Adds two matrices, value by value. Returns the new matrix.
        pub fn add(
            /// The first matrix.
            a: Self,
            /// The second matrix.
            b: Self,
        ) Self {
            var result: Self = undefined;
            for (&result.data, a.data, b.data) |*row, left, right| row.* = left + right;

            return result;
        }

        test add {
            const Mat2 = Matrix(f64, 2, 2);
            const a: Mat2 = .fromRows(.{ .{ 1, 2 }, .{ 3, 4 } });
            try std.testing.expectEqual(@Vector(2, f64){ 2, 4 }, a.add(a).data[0]);
        }

        /// Subtracts `b` from `a`, value by value. Returns the new matrix.
        pub fn sub(
            /// The first matrix.
            a: Self,
            /// The second matrix.
            b: Self,
        ) Self {
            var result: Self = undefined;
            for (&result.data, a.data, b.data) |*row, left, right| row.* = left - right;

            return result;
        }

        test sub {
            const Mat2 = Matrix(f64, 2, 2);
            const a: Mat2 = .fromRows(.{ .{ 1, 2 }, .{ 3, 4 } });
            try std.testing.expectEqual(Mat2.zero, a.sub(a));
        }

        /// Multiplies each value by one number. Returns the new matrix.
        pub fn scale(
            /// The matrix.
            matrix: Self,
            /// The number.
            factor: T,
        ) Self {
            var result: Self = undefined;
            for (&result.data, matrix.data) |*row, old| row.* = old * @as(Row, @splat(factor));

            return result;
        }

        test scale {
            const Mat2 = Matrix(f64, 2, 2);
            const a: Mat2 = .fromRows(.{ .{ 1, 2 }, .{ 3, 4 } });
            try std.testing.expectEqual(@Vector(2, f64){ 10, 20 }, a.scale(10).data[0]);
        }

        /// Multiplies two matrices (the matrix product).
        ///
        /// Returns a matrix with the rows of `matrix` and the columns of `other`.
        pub fn mul(
            /// The left matrix.
            matrix: Self,
            /// The right matrix. It must have as many rows as `matrix` has columns.
            other: anytype,
        ) Matrix(T, rows, @TypeOf(other).column_count) {
            const Other = @TypeOf(other);
            comptime assert(Other.row_count == columns);

            var result: Matrix(T, rows, Other.column_count) = .zero;
            for (&result.data, matrix.data) |*out, row| {
                inline for (0..columns) |index| {
                    out.* += @as(Other.Row, @splat(row[index])) * other.data[index];
                }
            }

            return result;
        }

        test mul {
            const Mat2 = Matrix(f64, 2, 2);
            const a: Mat2 = .fromRows(.{ .{ 1, 2 }, .{ 3, 4 } });
            try std.testing.expectEqual(@Vector(2, f64){ 7, 10 }, a.mul(a).data[0]);
        }

        /// Multiplies the matrix and a column vector, for example to move a point.
        ///
        /// Returns the new vector.
        pub fn apply(
            /// The matrix.
            matrix: Self,
            /// One value for each column.
            vector: Row,
        ) Column {
            var result: Column = undefined;
            inline for (0..rows) |index| result[index] = dot(matrix.data[index], vector);

            return result;
        }

        test apply {
            const Mat2 = Matrix(f64, 2, 2);
            const a: Mat2 = .fromRows(.{ .{ 1, 2 }, .{ 3, 4 } });
            try std.testing.expectEqual(@Vector(2, f64){ 5, 11 }, a.apply(.{ 1, 2 }));
        }

        /// Returns the matrix in which rows and columns are swapped.
        pub fn transpose(
            /// The matrix.
            matrix: Self,
        ) Matrix(T, columns, rows) {
            var result: Matrix(T, columns, rows) = undefined;
            for (0..rows) |row| {
                const values: [columns]T = matrix.data[row];
                for (values, 0..) |value, column| {
                    var out: [rows]T = result.data[column];
                    out[row] = value;
                    result.data[column] = out;
                }
            }

            return result;
        }

        test transpose {
            const Mat2 = Matrix(f64, 2, 2);
            const a: Mat2 = .fromRows(.{ .{ 1, 2 }, .{ 3, 4 } });
            try std.testing.expectEqual(@Vector(2, f64){ 1, 3 }, a.transpose().data[0]);
        }

        /// Calculates the determinant: the factor by which the matrix changes an area or a
        /// volume. Only for a square matrix.
        ///
        /// Returns the determinant. 0 means that the matrix has no inverse.
        pub fn determinant(
            /// The matrix.
            matrix: Self,
        ) T {
            comptime assert(rows == columns);

            var work = matrix;
            var result: T = 1;
            for (0..rows) |column| {
                const pivot = work.pivotRow(column);
                if (work.item(pivot, column) == 0) return 0;
                if (pivot != column) {
                    std.mem.swap(Row, &work.data[pivot], &work.data[column]);
                    result = -result;
                }
                result *= work.item(column, column);
                for (column + 1..rows) |row| {
                    const factor = work.item(row, column) / work.item(column, column);
                    work.data[row] -= @as(Row, @splat(factor)) * work.data[column];
                }
            }

            return result;
        }

        test determinant {
            const Mat2 = Matrix(f64, 2, 2);
            const a: Mat2 = .fromRows(.{ .{ 1, 2 }, .{ 3, 4 } });
            try std.testing.expectEqual(-2, a.determinant());
        }

        /// Finds the matrix that reverses this one. Only for a square matrix.
        ///
        /// Returns the inverse, or `null` when a pivot is exactly zero. A matrix that is
        /// almost singular gives a result with large errors.
        pub fn inverse(
            /// The matrix.
            matrix: Self,
        ) ?Self {
            comptime assert(rows == columns);

            var work = matrix;
            var result = identity();
            for (0..rows) |column| {
                const pivot = work.pivotRow(column);
                if (work.item(pivot, column) == 0) return null;
                std.mem.swap(Row, &work.data[pivot], &work.data[column]);
                std.mem.swap(Row, &result.data[pivot], &result.data[column]);

                const divisor: Row = @splat(work.item(column, column));
                work.data[column] /= divisor;
                result.data[column] /= divisor;
                for (0..rows) |row| {
                    if (row == column) continue;
                    const factor: Row = @splat(work.item(row, column));
                    work.data[row] -= factor * work.data[column];
                    result.data[row] -= factor * result.data[column];
                }
            }

            return result;
        }

        test inverse {
            const Mat2 = Matrix(f64, 2, 2);
            const a: Mat2 = .fromRows(.{ .{ 1, 2 }, .{ 3, 4 } });
            const back = a.inverse().?.apply(a.apply(.{ 1, 1 }));
            try std.testing.expectApproxEqAbs(1, back[0], 1e-12);
        }

        /// One value. A vector cannot take an index that is known only at run time.
        fn item(matrix: Self, row: usize, column: usize) T {
            const values: [columns]T = matrix.data[row];

            return values[column];
        }

        /// The row at or below `column` with the largest value in that column.
        fn pivotRow(matrix: Self, column: usize) usize {
            var best = column;
            for (column + 1..rows) |row| {
                if (@abs(matrix.item(row, column)) > @abs(matrix.item(best, column))) best = row;
            }

            return best;
        }
    };
}

test Matrix {
    const Mat2x3 = Matrix(f32, 2, 3);
    const m: Mat2x3 = .fromRows(.{ .{ 1, 2, 3 }, .{ 4, 5, 6 } });
    try std.testing.expectEqual(@Vector(2, f32){ 6, 15 }, m.apply(.{ 1, 1, 1 }));
}

/// Returns the dot product: the sum of the products of the items.
pub fn dot(
    /// A `@Vector` of numbers.
    a: anytype,
    /// A vector of the same type.
    b: @TypeOf(a),
) @typeInfo(@TypeOf(a)).vector.child {
    return @reduce(.Add, a * b);
}

test dot {
    const a: @Vector(3, f32) = .{ 1, 2, 3 };
    try std.testing.expectEqual(14, dot(a, a));
}

/// Returns the vector at a right angle to `a` and `b` (the cross product).
pub fn cross(
    /// The type of an item.
    comptime T: type,
    /// The first vector.
    a: @Vector(3, T),
    /// The second vector.
    b: @Vector(3, T),
) @Vector(3, T) {
    return .{
        a[1] * b[2] - a[2] * b[1],
        a[2] * b[0] - a[0] * b[2],
        a[0] * b[1] - a[1] * b[0],
    };
}

test cross {
    const z = cross(f32, .{ 1, 0, 0 }, .{ 0, 1, 0 });
    try std.testing.expectEqual(@Vector(3, f32){ 0, 0, 1 }, z);
}

/// Returns the length of a vector.
pub fn length(
    /// A `@Vector` of floats.
    vector: anytype,
) @typeInfo(@TypeOf(vector)).vector.child {
    return @sqrt(dot(vector, vector));
}

test length {
    try std.testing.expectEqual(5, length(@Vector(2, f32){ 3, 4 }));
}

/// Returns the vector with length 1 and the same direction, or `null` for a zero
/// vector.
pub fn normalize(
    /// A `@Vector` of floats.
    vector: anytype,
) ?@TypeOf(vector) {
    const size = length(vector);
    if (size == 0) return null;

    return vector / @as(@TypeOf(vector), @splat(size));
}

test normalize {
    const up = normalize(@Vector(2, f32){ 0, 9 }).?;
    try std.testing.expectEqual(@Vector(2, f32){ 0, 1 }, up);
    try std.testing.expectEqual(null, normalize(@Vector(2, f32){ 0, 0 }));
}

/// Makes a type for rotations in 3D. A quaternion holds a rotation in 4 numbers.
/// The methods expect a quaternion of length 1.
///
/// Returns the type.
pub fn Quaternion(
    /// A float type.
    comptime T: type,
) type {
    return struct {
        const Self = @This();
        const Vec3 = @Vector(3, T);

        /// The cosine of half the angle.
        w: T,
        /// The `x` part of the axis, times the sine of half the angle.
        x: T,
        /// The `y` part of the axis, times the sine of half the angle.
        y: T,
        /// The `z` part of the axis, times the sine of half the angle.
        z: T,

        /// No rotation.
        pub const identity: Self = .{ .w = 1, .x = 0, .y = 0, .z = 0 };

        /// Makes a rotation around an axis, by the right-hand rule.
        ///
        /// Returns the quaternion.
        pub fn fromAxisAngle(
            /// The axis. It must not be zero, or the program stops. Its length has no effect.
            axis: Vec3,
            /// The angle in radians.
            radians: T,
        ) Self {
            const unit = normalize(axis).?;
            const part = unit * @as(Vec3, @splat(@sin(radians / 2)));

            return .{ .w = @cos(radians / 2), .x = part[0], .y = part[1], .z = part[2] };
        }

        test fromAxisAngle {
            const none: Quaternion(f32) = .fromAxisAngle(.{ 0, 1, 0 }, 0);
            try std.testing.expectEqual(1, none.w);
        }

        /// Joins two rotations. Returns the rotation `b` and then the rotation `a`.
        pub fn mul(
            /// The second rotation.
            a: Self,
            /// The first rotation.
            b: Self,
        ) Self {
            return .{
                .w = a.w * b.w - a.x * b.x - a.y * b.y - a.z * b.z,
                .x = a.w * b.x + a.x * b.w + a.y * b.z - a.z * b.y,
                .y = a.w * b.y - a.x * b.z + a.y * b.w + a.z * b.x,
                .z = a.w * b.z + a.x * b.y - a.y * b.x + a.z * b.w,
            };
        }

        test mul {
            const Q = Quaternion(f64);
            const half: Q = .fromAxisAngle(.{ 0, 0, 1 }, std.math.pi / 2.0);
            const full = half.mul(half);
            try std.testing.expectApproxEqAbs(-1, full.rotate(.{ 1, 0, 0 })[0], 1e-12);
        }

        /// Returns the reverse rotation.
        pub fn conjugate(
            /// The rotation.
            q: Self,
        ) Self {
            return .{ .w = q.w, .x = -q.x, .y = -q.y, .z = -q.z };
        }

        test conjugate {
            const Q = Quaternion(f64);
            const turn: Q = .fromAxisAngle(.{ 0, 0, 1 }, 1);
            const back = turn.conjugate().rotate(turn.rotate(.{ 1, 0, 0 }));
            try std.testing.expectApproxEqAbs(1, back[0], 1e-12);
        }

        /// Returns `vector` after the rotation.
        pub fn rotate(
            /// The rotation.
            q: Self,
            /// The point or direction to turn.
            vector: Vec3,
        ) Vec3 {
            const axis: Vec3 = .{ q.x, q.y, q.z };
            const twice = cross(T, axis, vector) * @as(Vec3, @splat(2));

            return vector + @as(Vec3, @splat(q.w)) * twice + cross(T, axis, twice);
        }

        test rotate {
            const same = Quaternion(f32).identity.rotate(.{ 1, 2, 3 });
            try std.testing.expectEqual(@Vector(3, f32){ 1, 2, 3 }, same);
        }
    };
}

test Quaternion {
    const Q = Quaternion(f64);
    const turn: Q = .fromAxisAngle(.{ 0, 0, 1 }, std.math.pi);
    try std.testing.expectApproxEqAbs(-1, turn.rotate(.{ 1, 0, 0 })[0], 1e-12);
}

// An example inside a type runs only if a test names the type.
test {
    _ = Matrix(f64, 2, 2);
    _ = Quaternion(f64);
}
