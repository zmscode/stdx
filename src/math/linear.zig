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
///
/// ```zig
/// const Mat2x3 = Matrix(f32, 2, 3);
/// const m: Mat2x3 = .fromRows(.{ .{ 1, 2, 3 }, .{ 4, 5, 6 } });
/// // m.apply(.{ 1, 1, 1 }) is .{ 6, 15 }
/// ```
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
        ///
        /// ```zig
        /// const row: Matrix(f32, 2, 3).Row = .{ 1, 2, 3 };
        /// ```
        pub const Row = @Vector(columns, T);
        /// The type of one column.
        ///
        /// ```zig
        /// const column: Matrix(f32, 2, 3).Column = .{ 1, 2 };
        /// ```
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
        ///
        /// ```zig
        /// const m: stdx.math.Matrix(f32, 1, 2) = .fromRows(.{.{ 7, 8 }});
        /// const result = m.data[0]; // @Vector(2, f32){ 7, 8 }
        /// ```
        pub fn fromRows(
            /// The values. The first index is the row.
            values: [rows][columns]T,
        ) Self {
            var result: Self = undefined;
            for (&result.data, values) |*row, value| row.* = value;

            return result;
        }

        /// Returns the identity matrix, which does not change a vector. Only for a square
        /// matrix.
        ///
        /// ```zig
        /// const one: stdx.math.Matrix(f32, 2, 2) = .identity();
        /// const result = one.apply(.{ 5, 6 }); // @Vector(2, f32){ 5, 6 }
        /// ```
        pub fn identity() Self {
            comptime assert(rows == columns);

            var result = zero;
            inline for (0..rows) |index| result.data[index][index] = 1;

            return result;
        }

        /// Adds two matrices, value by value. Returns the new matrix.
        ///
        /// ```zig
        /// const Mat2 = stdx.math.Matrix(f64, 2, 2);
        /// const a: Mat2 = .fromRows(.{ .{ 1, 2 }, .{ 3, 4 } });
        /// const result = a.add(a).data[0]; // @Vector(2, f64){ 2, 4 }
        /// ```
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

        /// Subtracts `b` from `a`, value by value. Returns the new matrix.
        ///
        /// ```zig
        /// const Mat2 = stdx.math.Matrix(f64, 2, 2);
        /// const a: Mat2 = .fromRows(.{ .{ 1, 2 }, .{ 3, 4 } });
        /// const result = a.sub(a); // Mat2.zero
        /// ```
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

        /// Multiplies each value by one number. Returns the new matrix.
        ///
        /// ```zig
        /// const Mat2 = stdx.math.Matrix(f64, 2, 2);
        /// const a: Mat2 = .fromRows(.{ .{ 1, 2 }, .{ 3, 4 } });
        /// const result = a.scale(10).data[0]; // @Vector(2, f64){ 10, 20 }
        /// ```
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

        /// Multiplies two matrices (the matrix product).
        ///
        /// Returns a matrix with the rows of `matrix` and the columns of `other`.
        ///
        /// ```zig
        /// const Mat2 = stdx.math.Matrix(f64, 2, 2);
        /// const a: Mat2 = .fromRows(.{ .{ 1, 2 }, .{ 3, 4 } });
        /// const result = a.mul(a).data[0]; // @Vector(2, f64){ 7, 10 }
        /// ```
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

        /// Multiplies the matrix and a column vector, for example to move a point.
        ///
        /// Returns the new vector.
        ///
        /// ```zig
        /// const Mat2 = stdx.math.Matrix(f64, 2, 2);
        /// const a: Mat2 = .fromRows(.{ .{ 1, 2 }, .{ 3, 4 } });
        /// const result = a.apply(.{ 1, 2 }); // @Vector(2, f64){ 5, 11 }
        /// ```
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

        /// Returns the matrix in which rows and columns are swapped.
        ///
        /// ```zig
        /// const Mat2 = stdx.math.Matrix(f64, 2, 2);
        /// const a: Mat2 = .fromRows(.{ .{ 1, 2 }, .{ 3, 4 } });
        /// const result = a.transpose().data[0]; // @Vector(2, f64){ 1, 3 }
        /// ```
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

        /// Calculates the determinant: the factor by which the matrix changes an area or a
        /// volume. Only for a square matrix.
        ///
        /// Returns the determinant. 0 means that the matrix has no inverse.
        ///
        /// ```zig
        /// const Mat2 = stdx.math.Matrix(f64, 2, 2);
        /// const a: Mat2 = .fromRows(.{ .{ 1, 2 }, .{ 3, 4 } });
        /// const result = a.determinant(); // -2
        /// ```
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

        /// Finds the matrix that reverses this one. Only for a square matrix.
        ///
        /// Returns the inverse, or `null` when a pivot is exactly zero. A matrix that is
        /// almost singular gives a result with large errors.
        ///
        /// ```zig
        /// const Mat2 = stdx.math.Matrix(f64, 2, 2);
        /// const a: Mat2 = .fromRows(.{ .{ 1, 2 }, .{ 3, 4 } });
        /// const back = a.inverse().?.apply(a.apply(.{ 1, 1 }));
        /// const result = back[0]; // about 1
        /// ```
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

/// Returns the dot product: the sum of the products of the items.
///
/// ```zig
/// // Is an enemy in front of the player or behind them?
/// const facing: @Vector(2, f32) = .{ 1, 0 };
/// const to_enemy: @Vector(2, f32) = .{ 3, 4 };
/// // The dot product is positive when the two point in a similar direction.
/// const amount = stdx.math.dot(facing, to_enemy);
/// std.debug.assert(amount == 3); // positive: in front
/// ```
pub fn dot(
    /// A `@Vector` of numbers.
    a: anytype,
    /// A vector of the same type.
    b: @TypeOf(a),
) @typeInfo(@TypeOf(a)).vector.child {
    return @reduce(.Add, a * b);
}

/// Returns the vector at a right angle to `a` and `b` (the cross product).
///
/// ```zig
/// // Find the direction that a flat triangle faces, from two of its edges.
/// const edge_a: @Vector(3, f32) = .{ 2, 0, 0 };
/// const edge_b: @Vector(3, f32) = .{ 0, 3, 0 };
/// // The result is at a right angle to both edges.
/// const normal = stdx.math.cross(f32, edge_a, edge_b);
/// std.debug.assert(normal[2] == 6); // straight up the z axis
/// // The order of the arguments decides which side it points to.
/// std.debug.assert(stdx.math.cross(f32, edge_b, edge_a)[2] == -6);
/// ```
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

/// Returns the length of a vector.
///
/// ```zig
/// // The distance between two points on a map.
/// const home: @Vector(2, f32) = .{ 1, 1 };
/// const shop: @Vector(2, f32) = .{ 4, 5 };
/// // Subtract the points to get the way from one to the other, then measure it.
/// const distance = stdx.math.length(shop - home);
/// std.debug.assert(distance == 5);
/// ```
pub fn length(
    /// A `@Vector` of floats.
    vector: anytype,
) @typeInfo(@TypeOf(vector)).vector.child {
    return @sqrt(dot(vector, vector));
}

/// Returns the vector with length 1 and the same direction, or `null` for a zero
/// vector.
///
/// ```zig
/// // Move 10 units toward a target, however far away it is.
/// const way: @Vector(2, f32) = .{ 30, 40 };
/// // `normalize` keeps the direction and makes the length 1.
/// const direction = stdx.math.normalize(way).?;
/// const step = direction * @as(@Vector(2, f32), @splat(10));
/// std.debug.assert(@abs(step[0] - 6) < 1e-5 and @abs(step[1] - 8) < 1e-5);
/// // A zero vector has no direction.
/// std.debug.assert(stdx.math.normalize(@Vector(2, f32){ 0, 0 }) == null);
/// ```
pub fn normalize(
    /// A `@Vector` of floats.
    vector: anytype,
) ?@TypeOf(vector) {
    const size = length(vector);
    if (size == 0) return null;

    return vector / @as(@TypeOf(vector), @splat(size));
}

/// Makes a type for rotations in 3D. A quaternion holds a rotation in 4 numbers.
/// The methods expect a quaternion of length 1.
///
/// Returns the type.
///
/// ```zig
/// const Q = Quaternion(f64);
/// const turn: Q = .fromAxisAngle(.{ 0, 0, 1 }, std.math.pi);
/// // turn.rotate(.{ 1, 0, 0 })[0] is about -1
/// ```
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
        ///
        /// ```zig
        /// const none: stdx.math.Quaternion(f32) = .fromAxisAngle(.{ 0, 1, 0 }, 0);
        /// const result = none.w; // 1
        /// ```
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

        /// Joins two rotations. Returns the rotation `b` and then the rotation `a`.
        ///
        /// ```zig
        /// const Q = stdx.math.Quaternion(f64);
        /// const half: Q = .fromAxisAngle(.{ 0, 0, 1 }, std.math.pi / 2.0);
        /// const full = half.mul(half);
        /// const result = full.rotate(.{ 1, 0, 0 })[0]; // about -1
        /// ```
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

        /// Returns the reverse rotation.
        ///
        /// ```zig
        /// const Q = stdx.math.Quaternion(f64);
        /// const turn: Q = .fromAxisAngle(.{ 0, 0, 1 }, 1);
        /// const back = turn.conjugate().rotate(turn.rotate(.{ 1, 0, 0 }));
        /// const result = back[0]; // about 1
        /// ```
        pub fn conjugate(
            /// The rotation.
            q: Self,
        ) Self {
            return .{ .w = q.w, .x = -q.x, .y = -q.y, .z = -q.z };
        }

        /// Returns `vector` after the rotation.
        ///
        /// ```zig
        /// const same = stdx.math.Quaternion(f32).identity.rotate(.{ 1, 2, 3 });
        /// const result = same; // @Vector(3, f32){ 1, 2, 3 }
        /// ```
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
    };
}
