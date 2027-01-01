//! Small matrices, vectors and quaternions for graphics and geometry.
//!
//! Use it for transforms and rotations. A vector is a `@Vector`, so the operators
//! `+ - * /` work on it.
//!
//! The main declarations:
//! - `Matrix`: a matrix. You give its size at compile time.
//! - `dot`, `cross`, `length`, `normalise`: operations on vectors.
//! - `Quaternion`: a rotation in 3D.
//!
//! ```zig
//! // Turn a corner of a picture by 90 degrees about the origin.
//! const Mat2 = stdx.math.Matrix(f32, 2, 2);
//! const turn: Mat2 = .fromRows(.{ .{ 0, -1 }, .{ 1, 0 } });
//! const corner = turn.apply(.{ 4, 1 });
//! std.debug.assert(corner[0] == -1 and corner[1] == 4);
//! ```

const std = @import("std");
const assert = std.debug.assert;
const debug = @import("../debug/debug.zig");

/// Makes a matrix type of floats. The matrix stores the rows one after the other. The
/// compiler rejects sizes that do not agree.
///
/// Returns the type. The build fails if `T` is not a float type, or if a size is 0.
///
/// ```zig
/// const Mat2x3 = stdx.math.Matrix(f32, 2, 3);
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
        /// // Make a grey value from a colour. A 1 by 3 matrix holds one weight for each channel.
        /// const Weights = stdx.math.Matrix(f32, 1, 3);
        /// // A `Row` has one item for each column, so it can hold the red, green and blue values.
        /// const colour: Weights.Row = .{ 100, 200, 40 };
        /// const weights: Weights = .fromRows(.{.{ 0.25, 0.5, 0.25 }});
        /// const grey = weights.apply(colour)[0];
        /// std.debug.assert(grey == 135);
        /// ```
        pub const Row = @Vector(columns, T);
        /// The type of one column.
        ///
        /// ```zig
        /// // Count the parts that two products use: one row for each kind of part.
        /// const Parts = stdx.math.Matrix(f32, 2, 2);
        /// const per_product: Parts = .fromRows(.{ .{ 4, 6 }, .{ 1, 2 } });
        /// // The result of `apply` is a `Column`: one item for each row, here wheels and seats.
        /// const order: Parts.Row = .{ 10, 5 };
        /// const needed: Parts.Column = per_product.apply(order);
        /// std.debug.assert(needed[0] == 70 and needed[1] == 20);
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
        /// // Write a transform for 2D points as you see it on paper.
        /// const Transform = stdx.math.Matrix(f32, 2, 3);
        /// // Each inner list is one row. This one doubles the size and moves by (5, 1).
        /// const place: Transform = .fromRows(.{
        ///     .{ 2, 0, 5 },
        ///     .{ 0, 2, 1 },
        /// });
        /// // The third item of the point is 1, so that the move applies.
        /// const point = place.apply(.{ 3, 4, 1 });
        /// std.debug.assert(point[0] == 11 and point[1] == 9);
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
        /// matrix: the build fails for other sizes.
        ///
        /// ```zig
        /// // An object in a scene has no transform until the user sets one.
        /// const Mat3 = stdx.math.Matrix(f32, 3, 3);
        /// const transform: Mat3 = .identity();
        /// // The identity matrix keeps each point where it is.
        /// const point = transform.apply(.{ 5, 6, 1 });
        /// std.debug.assert(point[0] == 5 and point[1] == 6);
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
        /// // Add the stock of two warehouses. Rows are products, and columns are sizes.
        /// const Stock = stdx.math.Matrix(f32, 2, 2);
        /// const north: Stock = .fromRows(.{ .{ 3, 0 }, .{ 5, 2 } });
        /// const south: Stock = .fromRows(.{ .{ 1, 4 }, .{ 0, 2 } });
        /// // Each value is added to the value at the same place.
        /// const total = north.add(south);
        /// std.debug.assert(total.data[0][0] == 4 and total.data[1][1] == 4);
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
        /// // Find how much the temperatures of a 2 by 2 sensor grid changed.
        /// const Grid = stdx.math.Matrix(f32, 2, 2);
        /// const before: Grid = .fromRows(.{ .{ 20, 21 }, .{ 19, 20 } });
        /// const after: Grid = .fromRows(.{ .{ 22, 21 }, .{ 18, 25 } });
        /// // A positive value is a rise, and a negative value is a fall.
        /// const change = after.sub(before);
        /// std.debug.assert(change.data[0][0] == 2 and change.data[1][0] == -1);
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
        /// // Convert a table of sizes from metres to centimetres.
        /// const Sizes = stdx.math.Matrix(f64, 2, 2);
        /// const metres: Sizes = .fromRows(.{ .{ 2, 0.5 }, .{ 1.5, 3 } });
        /// // One call changes each value.
        /// const centimetres = metres.scale(100);
        /// std.debug.assert(centimetres.data[0][1] == 50);
        /// std.debug.assert(centimetres.data[1][0] == 150);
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
        /// Returns a matrix with the rows of `matrix` and the columns of `other`. The build
        /// fails if the sizes do not agree.
        ///
        /// ```zig
        /// // Join two steps into one transform: make a shape two times larger, then turn it.
        /// const Mat2 = stdx.math.Matrix(f64, 2, 2);
        /// const grow: Mat2 = .fromRows(.{ .{ 2, 0 }, .{ 0, 2 } });
        /// const turn: Mat2 = .fromRows(.{ .{ 0, -1 }, .{ 1, 0 } });
        /// // The right matrix applies first.
        /// const both = turn.mul(grow);
        /// // Use the joined matrix for each point of the shape.
        /// const point = both.apply(.{ 1, 0 });
        /// std.debug.assert(point[0] == 0 and point[1] == 2);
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
        /// // Find the cost of two recipes from the price of each ingredient.
        /// const Recipes = stdx.math.Matrix(f64, 2, 3);
        /// // Rows are recipes. Columns are the amounts of flour, eggs and milk.
        /// const amounts: Recipes = .fromRows(.{ .{ 2, 3, 1 }, .{ 4, 0, 2 } });
        /// const prices: Recipes.Row = .{ 1, 0.5, 2 };
        /// const costs = amounts.apply(prices);
        /// std.debug.assert(costs[0] == 5.5 and costs[1] == 8);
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

        /// Returns the transpose: row `i` of the result holds column `i` of this matrix.
        ///
        /// ```zig
        /// // A table has one row for each student and one column for each test.
        /// const Scores = stdx.math.Matrix(f32, 2, 3);
        /// const by_student: Scores = .fromRows(.{ .{ 7, 8, 9 }, .{ 4, 5, 6 } });
        /// // A report needs one row for each test.
        /// const by_test = by_student.transpose();
        /// // The first test now has the scores of both students in one row.
        /// std.debug.assert(by_test.data[0][0] == 7 and by_test.data[0][1] == 4);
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
        /// volume. Only for a square matrix: the build fails for other sizes.
        ///
        /// Returns the determinant. 0 means that the matrix has no inverse. Because of rounding
        /// errors, a matrix with no inverse can also give a small number that is not 0.
        ///
        /// ```zig
        /// // How much does a transform change the area of a shape?
        /// const Mat2 = stdx.math.Matrix(f64, 2, 2);
        /// const stretch: Mat2 = .fromRows(.{ .{ 3, 0 }, .{ 0, 2 } });
        /// // A shape gets 6 times the area.
        /// std.debug.assert(stretch.determinant() == 6);
        /// // This one puts all points on one line, so there is no way back.
        /// const flat: Mat2 = .fromRows(.{ .{ 1, 2 }, .{ 2, 4 } });
        /// std.debug.assert(flat.determinant() == 0);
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

        /// Finds the matrix that reverses this one. Only for a square matrix: the build fails
        /// for other sizes.
        ///
        /// Returns the inverse, or `null` when the matrix has none. A pivot that is no
        /// larger than the rounding error of its own calculation counts as zero. Thus a
        /// matrix that is very near to one without an inverse also gives `null`.
        ///
        /// ```zig
        /// // A map draws a world point on the screen. Which world point did the user click?
        /// const Mat2 = stdx.math.Matrix(f64, 2, 2);
        /// const to_screen: Mat2 = .fromRows(.{ .{ 4, 0 }, .{ 0, -2 } });
        /// // The inverse goes from the screen to the world. It is `null` if there is no way back.
        /// const to_world = to_screen.inverse() orelse return error.NoInverse;
        /// const world = to_world.apply(.{ 40, -10 });
        /// std.debug.assert(world[0] == 10 and world[1] == 5);
        /// ```
        pub fn inverse(
            /// The matrix.
            matrix: Self,
        ) ?Self {
            comptime assert(rows == columns);

            var work = matrix;
            var result = identity();
            // The size of the terms that made each value of `work`. The rounding
            // error of a value is in proportion to it.
            var terms = matrix;
            for (&terms.data) |*row| row.* = @abs(row.*);
            const noise: T = @as(T, @floatFromInt(rows)) * std.math.floatEps(T);

            for (0..rows) |column| {
                const pivot = work.pivotRow(column);
                const size = @abs(work.item(pivot, column));
                if (size <= noise * terms.item(pivot, column)) return null;
                std.mem.swap(Row, &work.data[pivot], &work.data[column]);
                std.mem.swap(Row, &result.data[pivot], &result.data[column]);
                std.mem.swap(Row, &terms.data[pivot], &terms.data[column]);

                const divisor: Row = @splat(work.item(column, column));
                work.data[column] /= divisor;
                result.data[column] /= divisor;
                terms.data[column] /= @abs(divisor);
                for (0..rows) |row| {
                    if (row == column) continue;
                    const factor: Row = @splat(work.item(row, column));
                    work.data[row] -= factor * work.data[column];
                    result.data[row] -= factor * result.data[column];
                    terms.data[row] += @abs(factor) * terms.data[column];
                }
            }

            return result;
        }

        /// Reads one value. A vector does not accept an index that the program gets at
        /// run time, so this function copies the row into an array first.
        ///
        /// Returns the value.
        fn item(
            /// The matrix to read.
            matrix: Self,
            /// The row, from 0.
            row: usize,
            /// The column, from 0.
            column: usize,
        ) T {
            const values: [columns]T = matrix.data[row];

            return values[column];
        }

        /// Finds the row to divide by in an elimination step: the row at or below `column`
        /// with the largest value in that column. A large divisor keeps the rounding error
        /// small.
        ///
        /// Returns the index of the row.
        fn pivotRow(
            /// The matrix to search.
            matrix: Self,
            /// The column, and the first row to look at.
            column: usize,
        ) usize {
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
/// // Move 10 units towards a target, however far away it is.
/// const way: @Vector(2, f32) = .{ 30, 40 };
/// // `normalise` keeps the direction and makes the length 1.
/// const direction = stdx.math.normalise(way).?;
/// const step = direction * @as(@Vector(2, f32), @splat(10));
/// std.debug.assert(@abs(step[0] - 6) < 1e-5 and @abs(step[1] - 8) < 1e-5);
/// // A zero vector has no direction.
/// std.debug.assert(stdx.math.normalise(@Vector(2, f32){ 0, 0 }) == null);
/// ```
pub fn normalise(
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
/// const Q = stdx.math.Quaternion(f64);
/// const turn: Q = .fromAxisAngle(.{ 0, 0, 1 }, std.math.pi);
/// // turn.rotate(.{ 1, 0, 0 })[0] is about -1
/// ```
pub fn Quaternion(
    /// A float type.
    comptime T: type,
) type {
    return struct {
        const Self = @This();
        /// A vector of 3 values of `T`, for an axis or a point.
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
        /// Returns the quaternion. Stops the program if `axis` is zero.
        ///
        /// ```zig
        /// // Turn a camera a quarter turn to the left, about the vertical `y` axis.
        /// const Q = stdx.math.Quaternion(f32);
        /// const left: Q = .fromAxisAngle(.{ 0, 1, 0 }, std.math.pi / 2.0);
        /// // The camera looked along -z. Now it looks along -x.
        /// const view = left.rotate(.{ 0, 0, -1 });
        /// std.debug.assert(@abs(view[0] + 1) < 1e-6 and @abs(view[2]) < 1e-6);
        /// ```
        pub fn fromAxisAngle(
            /// The axis. It must not be zero. Its length has no effect.
            axis: Vec3,
            /// The angle in radians.
            radians: T,
        ) Self {
            const found = normalise(axis);
            debug.assert(found != null, "the axis of a rotation is zero", .{});
            const unit = found.?;
            const part = unit * @as(Vec3, @splat(@sin(radians / 2)));

            return .{ .w = @cos(radians / 2), .x = part[0], .y = part[1], .z = part[2] };
        }

        /// Joins two rotations. Returns the rotation `b` and then the rotation `a`.
        ///
        /// ```zig
        /// // Join two moves of a robot arm into one rotation.
        /// const Q = stdx.math.Quaternion(f64);
        /// const tilt: Q = .fromAxisAngle(.{ 1, 0, 0 }, std.math.pi / 2.0);
        /// const swing: Q = .fromAxisAngle(.{ 0, 0, 1 }, std.math.pi / 2.0);
        /// // The arm tilts first and then swings, so `tilt` is the argument.
        /// const both = swing.mul(tilt);
        /// // The tip pointed along y. The tilt moves it to z, and the swing keeps it there.
        /// const tip = both.rotate(.{ 0, 1, 0 });
        /// std.debug.assert(@abs(tip[2] - 1) < 1e-12);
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
        /// // A ship is turned. Where is a world direction, as seen from the ship?
        /// const Q = stdx.math.Quaternion(f64);
        /// const heading: Q = .fromAxisAngle(.{ 0, 0, 1 }, std.math.pi / 2.0);
        /// // The conjugate is the reverse turn: from the world back to the ship.
        /// const local = heading.conjugate().rotate(.{ 0, 1, 0 });
        /// // The ship turned from x to y, so world y is straight ahead of it (its x).
        /// std.debug.assert(@abs(local[0] - 1) < 1e-12);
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
        /// // Turn each corner of a shape half a turn around the z axis.
        /// const Q = stdx.math.Quaternion(f32);
        /// const half_turn: Q = .fromAxisAngle(.{ 0, 0, 1 }, std.math.pi);
        /// var corners = [_]@Vector(3, f32){ .{ 1, 0, 0 }, .{ 0, 2, 0 } };
        /// // Make the rotation one time, then use it for each point.
        /// for (&corners) |*corner| corner.* = half_turn.rotate(corner.*);
        /// std.debug.assert(@abs(corners[0][0] + 1) < 1e-6);
        /// std.debug.assert(@abs(corners[1][1] + 2) < 1e-6);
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
