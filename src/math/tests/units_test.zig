const std = @import("std");
const math = @import("../math.zig");
const testing = std.testing;
const Angle = math.Angle;
const Distance = math.Distance;

test "Angle converts between units" {
    try testing.expectApproxEqAbs(std.math.pi, Angle.fromDegrees(180).radians, 1e-12);
    try testing.expectApproxEqAbs(90, Angle.fromTurns(0.25).degrees(), 1e-12);
    try testing.expectApproxEqAbs(0.5, Angle.fromRadians(std.math.pi).turns(), 1e-12);
    try testing.expectApproxEqAbs(1, Angle.fromDegrees(90).sin(), 1e-12);
    try testing.expectApproxEqAbs(-1, Angle.fromDegrees(180).cos(), 1e-12);
    try testing.expectEqual(0, Angle.zero.radians);
}

test "Angle arithmetic, wrap and shortest turn" {
    const right: Angle = .fromDegrees(90);
    try testing.expectApproxEqAbs(450, right.add(.fromTurns(1)).degrees(), 1e-9);
    try testing.expectApproxEqAbs(-270, right.sub(.fromTurns(1)).degrees(), 1e-9);
    try testing.expectApproxEqAbs(-180, right.scale(-2).degrees(), 1e-9);
    try testing.expectApproxEqAbs(270, right.scale(-1).wrapped().degrees(), 1e-9);
    try testing.expectEqual(0, Angle.fromRadians(-1e-300).wrapped().radians);

    const forwards: Angle = .shortest(.fromDegrees(350), .fromDegrees(10));
    const backwards: Angle = .shortest(.fromDegrees(10), .fromDegrees(350));
    try testing.expectApproxEqAbs(20, forwards.degrees(), 1e-9);
    try testing.expectApproxEqAbs(-20, backwards.degrees(), 1e-9);
    try testing.expectApproxEqAbs(-180, Angle.shortest(.zero, .fromTurns(0.5)).degrees(), 1e-9);
}

test "Angle parses a unit and writes degrees" {
    try testing.expectApproxEqAbs(90, (try Angle.parse("90deg")).degrees(), 1e-12);
    try testing.expectEqual(1.5, (try Angle.parse("1.5rad")).radians);
    try testing.expectApproxEqAbs(-90, (try Angle.parse("-0.25turn")).degrees(), 1e-12);
    try testing.expectError(error.UnknownUnit, Angle.parse("90"));
    try testing.expectError(error.UnknownUnit, Angle.parse("90grad"));
    try testing.expectError(error.InvalidCharacter, Angle.parse("deg"));
    try testing.expectError(error.Overflow, Angle.parse("1e999deg"));
    try testing.expectFmt("0deg", "{f}", .{Angle.zero});
}

test "Distance converts between units" {
    try testing.expectEqual(5000, Distance.init(5, .km).metres);
    try testing.expectApproxEqAbs(12, Distance.init(1, .ft).to(.in), 1e-12);
    try testing.expectApproxEqAbs(3, Distance.init(1, .yd).to(.ft), 1e-12);
    try testing.expectApproxEqAbs(1760, Distance.init(1, .mi).to(.yd), 1e-9);
    try testing.expectEqual(1852, Distance.init(1, .nmi).to(.m));
    for (std.enums.values(Distance.Unit)) |unit| {
        try testing.expectApproxEqRel(7, Distance.init(7, unit).to(unit), 1e-12);
    }
}

test "Distance arithmetic and order" {
    const one: Distance = .init(1, .m);
    const half: Distance = .init(50, .cm);
    try testing.expectEqual(1.5, one.add(half).metres);
    try testing.expectEqual(0.5, one.sub(half).metres);
    try testing.expectEqual(-2, one.scale(-2).metres);
    try testing.expectEqual(.gt, one.order(half));
    try testing.expectEqual(.eq, Distance.zero.order(.zero));
}

test "Distance parses each unit and writes metres" {
    try testing.expectEqual(5000, (try Distance.parse("5km")).metres);
    try testing.expectEqual(2e-9, (try Distance.parse("2nm")).metres);
    try testing.expectEqual(1852, (try Distance.parse("1nmi")).metres);
    try testing.expectError(error.UnknownUnit, Distance.parse("5"));
    try testing.expectError(error.UnknownUnit, Distance.parse("5KM"));
    try testing.expectError(error.InvalidCharacter, Distance.parse("km"));
    try testing.expectError(error.InvalidCharacter, Distance.parse("5 km"));
    try testing.expectError(error.Overflow, Distance.parse("1e308km"));
    try testing.expectFmt("1500m", "{f}", .{Distance.init(1.5, .km)});
}
