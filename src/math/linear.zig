//! Small matrices, vectors and quaternions. Each is a plain value of a fixed
//! size, so none needs an allocator. A vector is a `@Vector`.

const std = @import("std");
const assert = std.debug.assert;

/// A matrix of floats. The rows are stored one after the other.
///
/// The compiler rejects sizes that do not agree.
pub fn Matrix(comptime T: type, comptime rows: usize, comptime columns: usize) type {
    comptime assert(@typeInfo(T) == .float and rows > 0 and columns > 0);

    return struct {
        const Self = @This();

        pub const Row = @Vector(columns, T);
        pub const Column = @Vector(rows, T);
        pub const row_count = rows;
        pub const column_count = columns;

        data: [rows]Row,

        pub const zero: Self = .{ .data = @splat(@splat(0)) };

        pub fn fromRows(values: [rows][columns]T) Self {
            var result: Self = undefined;
            for (&result.data, values) |*row, value| row.* = value;

            return result;
        }

        pub fn identity() Self {
            comptime assert(rows == columns);

            var result = zero;
            inline for (0..rows) |index| result.data[index][index] = 1;

            return result;
        }

        pub fn add(a: Self, b: Self) Self {
            var result: Self = undefined;
            for (&result.data, a.data, b.data) |*row, left, right| row.* = left + right;

            return result;
        }

        pub fn sub(a: Self, b: Self) Self {
            var result: Self = undefined;
            for (&result.data, a.data, b.data) |*row, left, right| row.* = left - right;

            return result;
        }

        pub fn scale(matrix: Self, factor: T) Self {
            var result: Self = undefined;
            for (&result.data, matrix.data) |*row, old| row.* = old * @as(Row, @splat(factor));

            return result;
        }

        /// The matrix product. `other` has as many rows as this has columns.
        pub fn mul(matrix: Self, other: anytype) Matrix(T, rows, @TypeOf(other).column_count) {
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

        /// The product of the matrix and a column vector.
        pub fn apply(matrix: Self, vector: Row) Column {
            var result: Column = undefined;
            inline for (0..rows) |index| result[index] = dot(matrix.data[index], vector);

            return result;
        }

        pub fn transpose(matrix: Self) Matrix(T, columns, rows) {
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

        pub fn determinant(matrix: Self) T {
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

        /// Null when a pivot is exactly zero. A matrix that is almost singular
        /// gives a result with large errors.
        pub fn inverse(matrix: Self) ?Self {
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

/// The dot product of two vectors.
pub fn dot(a: anytype, b: @TypeOf(a)) @typeInfo(@TypeOf(a)).vector.child {
    return @reduce(.Add, a * b);
}

/// The vector at a right angle to `a` and `b`.
pub fn cross(comptime T: type, a: @Vector(3, T), b: @Vector(3, T)) @Vector(3, T) {
    return .{
        a[1] * b[2] - a[2] * b[1],
        a[2] * b[0] - a[0] * b[2],
        a[0] * b[1] - a[1] * b[0],
    };
}

pub fn length(vector: anytype) @typeInfo(@TypeOf(vector)).vector.child {
    return @sqrt(dot(vector, vector));
}

/// The vector with length 1 and the same direction. Null for a zero vector.
pub fn normalize(vector: anytype) ?@TypeOf(vector) {
    const size = length(vector);
    if (size == 0) return null;

    return vector / @as(@TypeOf(vector), @splat(size));
}

/// A rotation in 3D. Use quaternions of length 1.
pub fn Quaternion(comptime T: type) type {
    return struct {
        const Self = @This();
        const Vec3 = @Vector(3, T);

        w: T,
        x: T,
        y: T,
        z: T,

        pub const identity: Self = .{ .w = 1, .x = 0, .y = 0, .z = 0 };

        /// A turn of `radians` around `axis`, by the right-hand rule. The axis
        /// must not be zero.
        pub fn fromAxisAngle(axis: Vec3, radians: T) Self {
            const unit = normalize(axis).?;
            const part = unit * @as(Vec3, @splat(@sin(radians / 2)));

            return .{ .w = @cos(radians / 2), .x = part[0], .y = part[1], .z = part[2] };
        }

        /// The rotation `b` and then the rotation `a`.
        pub fn mul(a: Self, b: Self) Self {
            return .{
                .w = a.w * b.w - a.x * b.x - a.y * b.y - a.z * b.z,
                .x = a.w * b.x + a.x * b.w + a.y * b.z - a.z * b.y,
                .y = a.w * b.y - a.x * b.z + a.y * b.w + a.z * b.x,
                .z = a.w * b.z + a.x * b.y - a.y * b.x + a.z * b.w,
            };
        }

        /// The reverse rotation.
        pub fn conjugate(q: Self) Self {
            return .{ .w = q.w, .x = -q.x, .y = -q.y, .z = -q.z };
        }

        pub fn rotate(q: Self, vector: Vec3) Vec3 {
            const axis: Vec3 = .{ q.x, q.y, q.z };
            const twice = cross(T, axis, vector) * @as(Vec3, @splat(2));

            return vector + @as(Vec3, @splat(q.w)) * twice + cross(T, axis, twice);
        }
    };
}
