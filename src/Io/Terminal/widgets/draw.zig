//! Lines, boxes, progress bars, gradients, sparklines and spinners made of text.
//! Also lists, tables and scrollbars. See docs/widgets.md.
//!
//! Most functions that write take a target: a `std.Io.Terminal`, from the position
//! of the cursor, or a `Region` of a `Screen`, from its top left cell.
//! `writeList`, `writeTable`, `listRows` and `writeScrollbar` take a `Region`
//! only. A terminal without colour, a pipe or a file gets the same characters
//! without the colours and styles. Each set of characters has an `ascii` form, for an output that cannot
//! show Unicode.
//!
//! Widths are in cells, the columns of the terminal.
//!
//! ```zig
//! const draw = stdx.Io.Terminal.draw;
//!
//! try draw.writeRule(terminal, 40, .{ .title = "Build" });
//! try draw.writeProgressBar(terminal, 0.42, .{ .width = 30, .percent = true });
//! try terminal.writer.writeByte('\n');
//! try draw.writeBox(terminal, &.{ "3 tests passed", "0 failed" }, .{ .title = "Result" });
//! ```

const terminal_module = @import("../terminal.zig");
const glyph_module = @import("../screen/glyph.zig");
const list_module = @import("layout/list.zig");
const scrollbar_module = @import("controls/scrollbar.zig");
const rule_module = @import("layout/rule.zig");
const box_module = @import("layout/box.zig");
const gradient_module = @import("text/gradient.zig");
const progress_module = @import("charts/progress.zig");
const sparkline_module = @import("charts/sparkline.zig");
const spinner_module = @import("live/spinner.zig");
const safe_module = @import("text/safe.zig");
const fields_module = @import("text/fields.zig");
const columns_module = @import("layout/columns.zig");
const tree_module = @import("layout/tree.zig");
const bars_module = @import("charts/bars.zig");
const diverging_module = @import("charts/diverging.zig");
const histogram_module = @import("charts/histogram.zig");
const keys_module = @import("controls/keys.zig");
const dots_module = @import("charts/dots.zig");
const plot_module = @import("charts/plot.zig");
const line_chart_module = @import("charts/line_chart.zig");
const column_chart_module = @import("charts/column_chart.zig");
const banner_module = @import("text/banner.zig");
const meter_module = @import("charts/meter.zig");
const treemap_module = @import("charts/treemap.zig");

// docs:context const draw = stdx.Io.Terminal.draw;
// docs:context var area: stdx.Io.Terminal.Region = undefined;
// docs:context var done: f64 = undefined;
// docs:context var total: f64 = undefined;
// docs:context var files: []const []const u8 = undefined;

/// The rows of a banner.
pub const banner_height = banner_module.banner_height;
/// How `writeBanner` looks.
pub const BannerOptions = banner_module.BannerOptions;
/// The cells that a banner needs.
pub const bannerWidth = banner_module.bannerWidth;
/// Large block letters of 3 rows.
pub const writeBanner = banner_module.writeBanner;
/// How a meter looks.
pub const MeterOptions = meter_module.MeterOptions;
/// What chooses the style of a mark.
pub const MeterTone = meter_module.MeterTone;
/// One part of a stacked meter.
pub const MeterPart = meter_module.MeterPart;
/// A meter of small marks.
pub const writeMeter = meter_module.writeMeter;
/// A meter of several parts.
pub const writeStackedMeter = meter_module.writeStackedMeter;
/// One tile of a treemap.
pub const TreemapItem = treemap_module.TreemapItem;
/// The place of one tile.
pub const TreemapTile = treemap_module.TreemapTile;
/// How a treemap looks.
pub const TreemapOptions = treemap_module.TreemapOptions;
/// The most items of one level of a treemap.
pub const treemap_items_max = treemap_module.treemap_items_max;
/// Places the tiles of one level.
pub const layoutTreemap = treemap_module.layoutTreemap;
/// The item of the first level at a cell.
pub const treemapAt = treemap_module.treemapAt;
/// Coloured tiles whose areas show values.
pub const writeTreemap = treemap_module.writeTreemap;

pub const writeScrollbar = scrollbar_module.writeScrollbar;
pub const ScrollbarOptions = scrollbar_module.ScrollbarOptions;
pub const Scroll = scrollbar_module.Scroll;
pub const writeList = list_module.writeList;
pub const listRows = list_module.listRows;
pub const Row = list_module.Row;
pub const Rows = list_module.Rows;
pub const writeTable = list_module.writeTable;
pub const ListOptions = list_module.ListOptions;
pub const TableOptions = list_module.TableOptions;

/// The errors of the functions that draw: those of `writeStyled`.
pub const Error = terminal_module.StyleError;

pub const textWidth = glyph_module.textWidth;

/// The characters of one kind of line, for rules and boxes. Each one must be one
/// cell wide. Use a constant such as `.rounded`, or give your own characters.
///
/// ```zig
/// const box: draw.Box = .{ .width = 20, .line = .heavy };
/// ```
pub const Line = rule_module.Line;
/// Where a title or a line of text goes in its space.
///
/// ```zig
/// const alignment: draw.Alignment = .centre;
/// ```
pub const Alignment = rule_module.Alignment;
/// Writes `glyph` `count` times, with one style for all of them. `target` is a
/// `std.Io.Terminal` or a `Region`.
///
/// ```zig
/// try stdx.Io.Terminal.draw.writeRepeated(terminal, "═", 20, .{ .dim = true });
/// ```
///
/// Errors: those of `writeStyled`.
pub const writeRepeated = rule_module.writeRepeated;
/// How `writeRule` draws.
///
/// ```zig
/// const options: draw.RuleOptions = .{ .title = "Tests", .alignment = .centre };
/// ```
pub const RuleOptions = rule_module.RuleOptions;
/// Writes a line from left to right, to separate parts of the output, and then a
/// new line. `target` is a `std.Io.Terminal` or a `Region`.
///
/// ```zig
/// // ── Tests ─────────
/// try stdx.Io.Terminal.draw.writeRule(terminal, 18, .{ .title = "Tests" });
/// ```
///
/// Errors: those of `writeStyled`.
pub const writeRule = rule_module.writeRule;
/// A box that you write one line at a time: `top`, then `row` and `divider`, and
/// then `bottom`. Use it when you do not have all the rows at the start. Use
/// `writeBox` when you do.
///
/// ```zig
/// const box: stdx.Io.Terminal.draw.Box = .{ .width = 30, .line = .double };
/// try box.top(terminal, "Jobs");
/// try box.row(terminal, "compile");
/// try box.divider(terminal);
/// try box.row(terminal, "test");
/// try box.bottom(terminal);
/// ```
pub const Box = box_module.Box;
/// How `writeBox` draws. The fields with the names of `Box` mean the same.
///
/// ```zig
/// const options: draw.BoxOptions = .{ .title = "Result", .width = 30 };
/// ```
pub const BoxOptions = box_module.BoxOptions;
/// Writes a box around some rows of text. `target` is a `std.Io.Terminal` or a
/// `Region`. A `height` below 2 or a width below 2 writes nothing.
///
/// ```zig
/// // ╭─ Result ───────╮
/// // │ 3 tests passed │
/// // │ 0 failed       │
/// // ╰────────────────╯
/// try stdx.Io.Terminal.draw.writeBox(terminal, &.{ "3 tests passed", "0 failed" }, .{ .title = "Result" });
///
/// // A panel that fills a region of a screen.
/// try stdx.Io.Terminal.draw.writeBox(area, files, .{ .width = area.columns, .height = area.rows });
/// ```
///
/// Errors: those of `writeStyled`.
pub const writeBox = box_module.writeBox;
/// Colours that change in steps that look equal, from one to the next. It mixes
/// them with `stdx.colour.Rgb.mix`.
///
/// ```zig
/// const grey: draw.Gradient = .{ .stops = &.{ .{ .r = 80, .g = 80, .b = 80 }, .{ .r = 200, .g = 200, .b = 200 } } };
/// ```
pub const Gradient = gradient_module.Gradient;
/// Writes `text` with a colour for each cell, from a gradient. It writes no new
/// line. `target` is a `std.Io.Terminal` or a `Region`. A terminal without 24-bit
/// colour can show other colours.
///
/// A `gradient` with no stops stops the program in a safe build, unless `text` has
/// no cells.
///
/// ```zig
/// const sunset: stdx.Io.Terminal.draw.Gradient = .{ .stops = &.{
///     .{ .r = 255, .g = 94, .b = 98 },
///     .{ .r = 255, .g = 195, .b = 113 },
/// } };
/// try stdx.Io.Terminal.draw.writeGradient(terminal, "stdx", sunset, .{ .bold = true });
/// ```
///
/// Errors: those of `writeStyled`.
pub const writeGradient = gradient_module.writeGradient;
/// The characters of a progress bar. Each one must be one cell wide.
///
/// ```zig
/// const dots: draw.Fill = .{ .full = "•", .empty = "·" };
/// ```
pub const Fill = progress_module.Fill;
/// How `writeProgressBar` draws.
///
/// ```zig
/// const options: draw.ProgressOptions = .{ .width = 30, .fill = .shades, .percent = true };
/// ```
pub const ProgressOptions = progress_module.ProgressOptions;
/// Writes a progress bar, with no new line. To move the bar on a terminal, write
/// `\r` and then write it again. `target` is a `std.Io.Terminal` or a `Region`.
///
/// ```zig
/// try terminal.writer.writeByte('\r');
/// try stdx.Io.Terminal.draw.writeProgressBar(terminal, done / total, .{ .percent = true });
/// try terminal.writer.flush();
/// ```
///
/// A cell shows as full only when its work is done, and the percentage rounds
/// down. Thus 100% shows only at the end.
///
/// Errors: those of `writeStyled`.
pub const writeProgressBar = progress_module.writeProgressBar;
/// The characters of a sparkline, from the lowest to the highest. A sparkline is a
/// chart in one line of text.
///
/// ```zig
/// const levels: draw.Levels = .ascii;
/// ```
pub const Levels = sparkline_module.Levels;
/// How `writeSparkline` draws.
///
/// ```zig
/// const options: draw.SparklineOptions = .{ .max = 100 };
/// ```
pub const SparklineOptions = sparkline_module.SparklineOptions;
/// Writes a small chart with one cell for each value, and no new line.
///
/// ```zig
/// // ▁▂▄█▄
/// try stdx.Io.Terminal.draw.writeSparkline(terminal, &.{ 0, 1, 3, 7, 3 }, .{});
/// ```
///
/// A value of 0 gets the lowest character. A value above `max` gets the highest.
/// With a largest value or a `max` of 0, each value gets the lowest character.
/// `target` is a `std.Io.Terminal` or a `Region`.
///
/// Errors: those of `writeStyled`.
pub const writeSparkline = sparkline_module.writeSparkline;
/// The frames of an animation that shows that work continues. Each frame is one
/// cell wide.
///
/// ```zig
/// const clock: draw.Spinner = .{ .frames = &.{ "◐", "◓", "◑", "◒" } };
/// ```
pub const Spinner = spinner_module.Spinner;
/// Which part of a text that is too long goes away.
pub const Cut = safe_module.Cut;
/// How `truncate` cuts.
pub const TruncateOptions = safe_module.TruncateOptions;
/// Cuts a text to a width at a character border, and marks the cut.
pub const truncate = safe_module.truncate;
/// Rows of cells that line up, for a report.
pub const Columns = columns_module.Columns;
/// What `fitWidths` fits.
pub const FitOptions = columns_module.FitOptions;
/// Gives each column a width, and drops columns in a narrow space.
pub const fitWidths = columns_module.fitWidths;
/// One line of `writeBars`.
pub const Bar = bars_module.Bar;
/// How `writeBars` draws.
pub const BarsOptions = bars_module.BarsOptions;
/// Ranked bars: a label, a bar and a value on each line.
pub const writeBars = bars_module.writeBars;
/// The guides of a tree, one node at a time.
pub const Tree = tree_module.Tree;
/// One pair of `writeFields`.
pub const Field = fields_module.Field;
/// How `writeFields` draws.
pub const FieldsOptions = fields_module.FieldsOptions;
/// Pairs of a name and a value, with the values in one column.
pub const writeFields = fields_module.writeFields;
/// One line that changes in place, for progress without a full screen.
pub const LiveLine = @import("live/LiveLine.zig");
/// The characters of a diverging bar.
pub const DivergingGlyphs = diverging_module.DivergingGlyphs;
/// How `writeDivergingBar` draws.
pub const DivergingOptions = diverging_module.DivergingOptions;
/// A bar from a centre line to the left or the right.
pub const writeDivergingBar = diverging_module.writeDivergingBar;
/// The counts of `bin`.
pub const Bins = histogram_module.Bins;
/// The range that `bin` cuts into bins.
pub const BinOptions = histogram_module.BinOptions;
/// Counts samples in bins of equal size.
pub const bin = histogram_module.bin;
/// How `writeHistogram` draws.
pub const HistogramOptions = histogram_module.HistogramOptions;
/// One line for each bin: its label, a bar and its count.
pub const writeHistogram = histogram_module.writeHistogram;
/// Which way the bars of a histogram go.
pub const HistogramDirection = @import("charts/histogram.zig").HistogramDirection;
/// How `writeHints` and `writeKeyHelp` draw.
pub const HintsOptions = keys_module.HintsOptions;
/// The keys of a program in one line.
pub const writeHints = keys_module.writeHints;
/// Each key on its own line.
pub const writeKeyHelp = keys_module.writeKeyHelp;
/// A few rows that change in place at the cursor.
pub const InlineView = @import("live/InlineView.zig");
/// The characters of a dot canvas and of a chart.
pub const Marks = dots_module.Marks;
/// A grid of Braille dots that draws into a `Region`.
pub const Dots = dots_module.Dots;
/// The values of one line, or of one set of columns.
pub const Series = plot_module.Series;
/// The most series of one chart.
pub const series_max = plot_module.series_max;
/// How a line chart shows its values.
pub const ChartKind = line_chart_module.ChartKind;
/// How `writeLineChart` draws.
pub const LineChartOptions = line_chart_module.LineChartOptions;
/// Where the parts of a line chart are.
pub const ChartPlot = line_chart_module.ChartPlot;
/// The values of one series in one column of a plot.
pub const ChartSample = line_chart_module.ChartSample;
/// Gives where `writeLineChart` puts the plot.
pub const lineChartPlot = line_chart_module.lineChartPlot;
/// A line chart or a scatter chart, with axes and a legend.
pub const writeLineChart = line_chart_module.writeLineChart;
/// How `writeColumnChart` draws.
pub const ColumnChartOptions = column_chart_module.ColumnChartOptions;
/// Vertical bars from zero, with a y axis.
pub const writeColumnChart = column_chart_module.writeColumnChart;
const rings_module = @import("live/rings.zig");
const motion_module = @import("live/motion.zig");
const presets_module = @import("live/presets.zig");
const stats_module = @import("live/stats.zig");
const panels_module = @import("live/panels.zig");
/// A large spinner: a ring of dots with an arc that turns.
pub const Ring = rings_module.Ring;
/// A window of lit cells that moves along a line.
pub const LinearSpinner = motion_module.LinearSpinner;
/// A wide bar that bounces, loops, squeezes or radiates.
pub const BarSpinner = motion_module.BarSpinner;
/// More animations of one cell for `Spinner`.
pub const spinners = presets_module;
/// A row of spinner frames that moves as a wave.
pub const writeWave = presets_module.writeWave;
/// What `writeStat` shows.
pub const StatOptions = stats_module.StatOptions;
/// A tile with a large value, its change and its history.
pub const writeStat = stats_module.writeStat;
/// How `writeGauge` looks.
pub const GaugeOptions = stats_module.GaugeOptions;
/// A bar with a label and limits.
pub const writeGauge = stats_module.writeGauge;
/// A region as rows and columns of equal tiles.
pub const grid = panels_module.grid;
/// How `panel` looks.
pub const PanelOptions = panels_module.PanelOptions;
/// A border with a title, and the space inside it.
pub const panel = panels_module.panel;
