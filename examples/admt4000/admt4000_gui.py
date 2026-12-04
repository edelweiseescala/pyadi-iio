# Copyright (C) 2026 Analog Devices, Inc.
#
# SPDX short identifier: ADIBSD
"""ADMT4000 evaluation GUI (PySide6 + Harmonic Design System).

Desktop front end for the admt4000_app.py routines, built on hds_pyside6
(the Harmonic Design System widget library for PySide6). Requires:

    pip install PySide6 matplotlib
    pip install <path to hds_pyside6>   # from medpump-agentic-ai

Fonts: HDS uses Barlow (titles) and Inter (body). Install both from Google
Fonts, otherwise Qt falls back to the system font.

Usage:
    python admt4000_app.py
    python admt4000_gui.py

Hardware rules this GUI follows (see the hds-iio-dashboard skill):
- ONE IIO connection for the whole session, shared by live monitoring and
  every action behind a lock. Opening a second connection to these boards
  is unreliable, and the no-OS IIO server accepts a single client.
- The TMC5240 motor is optional (admt4000_kit); every action drives it, so
  actions are locked with a reason when it's missing.
- On the serial board, once live monitoring's rx() has run, writes to the
  admt_evb control device (magnetic reset, power-down) fail for the rest of
  that connection, so those actions are locked until Reconnect.
- The connection is released cleanly on Disconnect and on close.
"""

import gc
import sys
import threading
from collections import deque

import admt4000_app as core
import numpy as np
from hds_pyside6 import (
    AppDomain,
    ButtonKind,
    ButtonSize,
    CardDensity,
    HdsAppShell,
    HdsButton,
    HdsCard,
    HdsCheckbox,
    HdsInlineMessage,
    HdsInputField,
    HdsRadioButton,
    HdsTag,
    InlineMessageStatus,
    InputStatus,
    build_graph_and_controls_content,
    tokens,
)
from hds_pyside6.tag import TagStatus
from matplotlib.backends.backend_qtagg import FigureCanvasQTAgg as FigureCanvas
from matplotlib.figure import Figure
from PySide6.QtCore import QObject, QSettings, Signal
from PySide6.QtWidgets import (
    QApplication,
    QButtonGroup,
    QHBoxLayout,
    QLabel,
    QMessageBox,
    QPlainTextEdit,
    QVBoxLayout,
    QWidget,
)

APP_NAME = "ADMT4000 Evaluation"

# hmc.color.dataviz.categorical.* (hds-data-viz). Series colors come from
# the categorical palette, not the system/status colors.
DATAVIZ_1 = "#1694ca"  # hmc.color.dataviz.categorical.1 -> teal.500
DATAVIZ_2 = "#e76423"  # hmc.color.dataviz.categorical.2 -> orange.500
DATAVIZ_3 = "#8e3dc7"  # hmc.color.dataviz.categorical.3 -> purple.700

# Live view follows basic_example.py: buffered rx() of 20 samples per read,
# every 100 ms, plotting the last 200 samples.
RX_BUFFER_SIZE = 20
LIVE_INTERVAL_S = 0.1
LIVE_WINDOW_SAMPLES = 200
MAX_CONSECUTIVE_ERRORS = 5
OUTPUT_MAX_LINES = 5000

# Job keys
CALIBRATION = "calibration"
MAGNETIC_RESET = "magnetic_reset"
MOTOR_MOVE = "motor_move"
POWERDOWN = "powerdown"

JOB_TITLES = {
    CALIBRATION: "Calibration",
    MAGNETIC_RESET: "Magnetic reset",
    MOTOR_MOVE: "Motor move",
    POWERDOWN: "Power-down",
}


################################################################################
# Device session: the one connection, live monitoring, and action jobs
################################################################################
class DeviceSession(QObject):
    """Owns the single IIO connection. Signals are emitted from worker
    threads; Qt queues them onto the GUI thread."""

    log_message = Signal(str, object)  # text, TagStatus -> system log panel
    output_line = Signal(str, str)  # job key, line -> that tab's output
    state_changed = Signal()
    live_sample = Signal(object)  # dict
    job_result = Signal(str, object)  # job key, on_result payload
    job_finished = Signal(str, bool)  # job key, succeeded

    def __init__(self):
        super().__init__()
        self.dev = None
        self.uri = None
        self.reversed_shaft = False
        self.has_motor = False
        self.rx_started = False
        self.connecting = False
        self.live_running = False
        self.job = None
        self._lock = threading.Lock()
        self._live_stop = threading.Event()
        self._live_thread = None

    @property
    def connected(self):
        return self.dev is not None

    @property
    def busy(self):
        return self.connecting or self.job is not None

    # -- connection -------------------------------------------------------
    def connect(self, uri, reversed_shaft):
        if self.busy or self.connected:
            return
        self.connecting = True
        self.state_changed.emit()
        self.log_message.emit(f"Connecting to {uri}...", TagStatus.INFO)
        threading.Thread(
            target=self._connect_worker, args=(uri, reversed_shaft), daemon=True
        ).start()

    def _connect_worker(self, uri, reversed_shaft):
        try:
            dev = core.admt4000_kit(
                uri=uri, motor_direction=1 if reversed_shaft else -1
            )
            # Must be set before the first rx(): the buffer is created on
            # first use and these settings don't apply to an existing one.
            dev.sensor.rx_output_type = "SI"
            dev.sensor.rx_buffer_size = RX_BUFFER_SIZE
            dev.sensor.rx_enabled_channels = [0, 1]  # turns, angle
            # libiio v1 pipelines 4 blocks by default (~500 ms of lag in
            # live view); no effect on libiio 0.x.
            if hasattr(dev.sensor, "rx_buffer_num_blocks"):
                dev.sensor.rx_buffer_num_blocks = 1
            with self._lock:
                self.dev = dev
                self.uri = uri
                self.reversed_shaft = reversed_shaft
                self.has_motor = dev.motor is not None
                self.rx_started = False
            self.log_message.emit(f"Connected to {uri}.", TagStatus.SUCCESS)
            if not self.has_motor:
                self.log_message.emit(
                    "No TMC5240 motor controller found. Live monitoring works;"
                    " actions that move the motor are unavailable.",
                    TagStatus.WARNING,
                )
        except Exception as e:  # noqa: BLE001
            self.log_message.emit(
                f"Cannot connect to {uri}: {e}. Check the URI (COM port and"
                " baud rate, or IP address), close other IIO clients such as"
                " IIO Oscilloscope, or reset the board.",
                TagStatus.ERROR,
            )
        finally:
            self.connecting = False
            self.state_changed.emit()

    def disconnect(self, quiet=False):
        if self.job is not None:
            return
        self.stop_live()
        self._release(timeout=5.0)
        if not quiet:
            self.log_message.emit("Disconnected.", TagStatus.INFO)
        self.state_changed.emit()

    def reconnect(self):
        uri, reversed_shaft = self.uri, self.reversed_shaft
        if uri is None or self.job is not None:
            return
        self.disconnect(quiet=True)
        self.connect(uri, reversed_shaft)

    def _release(self, timeout):
        """Drop every reference to the device so libiio frees the buffer and
        then the context, closing the connection cleanly. A force-killed
        client can leave the board serving a dead connection."""
        acquired = self._lock.acquire(timeout=timeout)
        try:
            self.dev = None
            self.has_motor = False
            self.rx_started = False
            gc.collect()
        finally:
            if acquired:
                self._lock.release()

    def shutdown(self):
        self.stop_live()
        self._release(timeout=5.0)

    # -- live monitoring ----------------------------------------------------
    def start_live(self, interval_s):
        if not self.connected or self.busy or self.live_running:
            return
        self._live_stop.clear()
        self.live_running = True
        self.state_changed.emit()
        self.log_message.emit(
            f"Live monitoring started: buffered rx() of {RX_BUFFER_SIZE} samples"
            f" every {interval_s:g} s.",
            TagStatus.INFO,
        )
        self._live_thread = threading.Thread(
            target=self._live_worker, args=(interval_s,), daemon=True
        )
        self._live_thread.start()

    def stop_live(self):
        thread = self._live_thread
        if thread is None:
            return
        self._live_stop.set()
        thread.join(timeout=5.0)
        self._live_thread = None

    def _live_worker(self, interval_s):
        errors = 0
        first_rx = not self.rx_started
        while not self._live_stop.is_set():
            try:
                with self._lock:
                    if self.dev is None:
                        break
                    sensor = self.dev.sensor
                    turns_samples, angle_samples = sensor.rx()
                    self.rx_started = True
                    # Turn count from the attribute (fractional, counts
                    # quarter turns), like every example script.
                    turns = sensor.turns.processed
                    temp_c = (
                        (sensor.temp.raw + sensor.temp.offset)
                        * sensor.temp.scale
                        / 1000
                    )
                    faults = sensor.faults
                errors = 0
                if first_rx:
                    first_rx = False
                    self.state_changed.emit()  # rx_started locks some actions
                angle = float(angle_samples[-1])
                self.live_sample.emit(
                    {
                        "angle_samples": np.asarray(angle_samples, dtype=float),
                        "turns_samples": np.asarray(turns_samples, dtype=float),
                        "angle": angle,
                        "turns": turns,
                        "abs_angle": angle + np.floor(turns) * core.FULL_TURN,
                        "temp_c": temp_c,
                        "faults": faults,
                    }
                )
            except Exception as e:  # noqa: BLE001
                errors += 1
                self.log_message.emit(f"Live read failed: {e}", TagStatus.ERROR)
                if errors >= MAX_CONSECUTIVE_ERRORS:
                    self.log_message.emit(
                        "Too many consecutive read failures, so live monitoring"
                        " stopped. Reconnect or reset the board.",
                        TagStatus.ERROR,
                    )
                    break
            self._live_stop.wait(interval_s)
        self.live_running = False
        self.log_message.emit("Live monitoring stopped.", TagStatus.INFO)
        self.state_changed.emit()

    # -- action jobs ----------------------------------------------------------
    def action_blocker(self, needs_control_device):
        """Why an action can't run right now, or None if it can."""
        if self.connecting:
            return "Connecting to the board..."
        if not self.connected:
            return "Connect to the board on the Live tab first."
        if self.job is not None:
            return f"{JOB_TITLES[self.job]} is running. Wait for it to finish."
        if not self.has_motor:
            return (
                "This board has no TMC5240 motor controller, and this action"
                " drives the motor."
            )
        if needs_control_device and self.rx_started:
            return (
                "Live monitoring has run on this connection, which stops coil"
                " and power control from working on this board. Select"
                " Reconnect on the Live tab to use this action."
            )
        return None

    def run_job(self, key, target, args, kwargs, needs_control_device=False):
        if self.action_blocker(needs_control_device) is not None:
            return
        self.stop_live()
        self.job = key
        self.state_changed.emit()
        self.log_message.emit(f"{JOB_TITLES[key]} started.", TagStatus.INFO)
        threading.Thread(
            target=self._job_worker, args=(key, target, args, kwargs), daemon=True
        ).start()

    def _job_worker(self, key, target, args, kwargs):
        def log(message):
            for line in str(message).splitlines() or [""]:
                self.output_line.emit(key, line)
                stripped = line.strip()
                if stripped.startswith("ERROR"):
                    self.log_message.emit(stripped, TagStatus.ERROR)
                elif stripped in ("PASSED", "FAILED"):
                    status = (
                        TagStatus.SUCCESS if stripped == "PASSED" else TagStatus.ERROR
                    )
                    self.log_message.emit(f"{JOB_TITLES[key]}: {stripped}", status)

        ok = False
        try:
            with self._lock:
                kwargs = dict(kwargs, log=log, dev=self.dev)
                if "on_result" in kwargs:
                    kwargs["on_result"] = lambda data: self.job_result.emit(key, data)
                target(*args, **kwargs)
            ok = True
            self.log_message.emit(f"{JOB_TITLES[key]} finished.", TagStatus.SUCCESS)
        except Exception as e:  # noqa: BLE001
            self.output_line.emit(key, f"ERROR: {e}")
            self.log_message.emit(f"{JOB_TITLES[key]} failed: {e}", TagStatus.ERROR)
        finally:
            self.job = None
            self.job_finished.emit(key, ok)
            self.state_changed.emit()


################################################################################
# HDS building blocks
################################################################################
def _group(*widgets, horizontal=False, spacing=tokens.DM_300):
    group = QWidget()
    group.setStyleSheet("background: transparent;")
    layout = QHBoxLayout(group) if horizontal else QVBoxLayout(group)
    layout.setContentsMargins(0, 0, 0, 0)
    layout.setSpacing(spacing)
    for w in widgets:
        layout.addWidget(w)
    if horizontal:
        layout.addStretch()
    return group


def _description(text):
    """Wrapping Body S paragraph (the card header subtitle doesn't wrap)."""
    label = QLabel(text)
    label.setWordWrap(True)
    family, weight, size, line_height = tokens.BODY_S
    label.setStyleSheet(
        f"color: {tokens.CONTENT_MEDIUM}; background: transparent;"  # hmc.color.content.medium
        f' font-family: "{family}"; font-weight: {weight}; font-size: {size}px;'
    )
    return label


def _card(title, *widgets, description=None):
    card = HdsCard(density=CardDensity.MEDIUM)
    card.add_header(title)
    if description:
        widgets = (_description(description),) + widgets
    card.addWidget(_group(*widgets))
    return card


def _output_card(output):
    output.setMinimumHeight(220)
    return _card("Output", output)


def _number_field(label, default, helper=""):
    field = HdsInputField(label=label, placeholder=str(default), helper_text=helper)
    field.setText(str(default))
    return field


def _read_number(field, kind):
    """Parse an HdsInputField; flag it in the HDS error state if invalid."""
    text = field.text().strip()
    try:
        value = kind(text)
    except ValueError:
        field.status = InputStatus.ERROR
        field.setHelperText(
            "Enter a whole number." if kind is int else "Enter a number."
        )
        return None
    field.status = InputStatus.NORMAL
    field.setHelperText("")
    return value


def _output_box():
    box = QPlainTextEdit()
    box.setReadOnly(True)
    box.setMaximumBlockCount(OUTPUT_MAX_LINES)
    box.setStyleSheet(
        f"""
        QPlainTextEdit {{
            background: {tokens.LAYOUT_CONTAINER};  /* hmc.color.layout.container */
            color: {tokens.CONTENT_DEFAULT};         /* hmc.color.content.default */
            border: 1px solid {tokens.LAYOUT_DIVIDER_DEFAULT};
            border-radius: {tokens.RADIUS_STANDARD}px;
            padding: {tokens.DM_200}px;
            font-family: "{tokens.FONT_FAMILY_BODY}";
            font-size: 12px;
        }}
        QPlainTextEdit:focus {{
            border: {tokens.FOCUS_RING_WIDTH}px solid {tokens.FOCUS_RING_COLOR};
        }}
        """
        + tokens.hds_scrollbar_qss()
    )
    return box


class _Chart:
    """matplotlib figure styled for the light HDS canvas (same treatment as
    the medpump hds_pyside6 demos)."""

    def __init__(self, rows):
        # Constrained layout re-fits labels on every resize (tight_layout
        # only fits once, before the canvas gets its final size).
        self.figure = Figure(figsize=(9, 2.6 * rows), layout="constrained")
        self.figure.patch.set_facecolor(tokens.LAYOUT_CONTAINER)
        self.canvas = FigureCanvas(self.figure)
        self.axes = list(np.atleast_1d(self.figure.subplots(rows, 1)))

    def style(self, ax, title, xlabel, ylabel):
        ax.set_facecolor(tokens.LAYOUT_CONTAINER)
        ax.set_title(title, color=tokens.CONTENT_DEFAULT, fontsize=10, loc="left")
        ax.set_xlabel(xlabel, color=tokens.CONTENT_MEDIUM, fontsize=9)
        ax.set_ylabel(ylabel, color=tokens.CONTENT_MEDIUM, fontsize=9)
        ax.tick_params(colors=tokens.CONTENT_MEDIUM, labelsize=8)
        ax.grid(True, color=tokens.LAYOUT_DIVIDER_WEAKEST, linewidth=0.8)
        for spine in ("top", "right"):
            ax.spines[spine].set_visible(False)
        for spine in ("bottom", "left"):
            ax.spines[spine].set_color(tokens.LAYOUT_DIVIDER_DEFAULT)

    def legend(self, ax):
        if ax.get_legend_handles_labels()[0]:
            ax.legend(
                loc="best",
                fontsize=8,
                facecolor=tokens.LAYOUT_CONTAINER,  # hmc.color.layout.container
                edgecolor=tokens.LAYOUT_DIVIDER_WEAKEST,
                framealpha=0.9,
            )

    def draw(self):
        self.canvas.draw_idle()


################################################################################
# Main window
################################################################################
class Admt4000Window(HdsAppShell):
    def __init__(self, session):
        self._session = session
        self._settings = QSettings("Analog Devices", APP_NAME)
        self._outputs = {}
        self._run_buttons = {}  # job key -> (button, needs_control_device)
        self._blocked_messages = {}  # job key -> HdsInlineMessage
        self._live = {
            "angle": deque(maxlen=LIVE_WINDOW_SAMPLES),
            "turns": deque(maxlen=LIVE_WINDOW_SAMPLES),
        }
        self._cal_results = {}
        self._mr_steps = []
        self._motor_positions = []

        # HdsAppShell builds every domain's content during construction, so
        # the builders only create widgets; signals are wired afterwards.
        super().__init__(
            APP_NAME,
            [
                AppDomain("Live", self._build_live),
                AppDomain("Calibration", self._build_calibration),
                # AppDomain("Magnetic reset", self._build_magnetic_reset),
                AppDomain("Motor move", self._build_motor_move),
                # AppDomain("Power-down", self._build_powerdown),
            ],
        )
        self.setWindowTitle(APP_NAME)

        session.log_message.connect(self.log)
        session.output_line.connect(self._on_output_line)
        session.state_changed.connect(self._refresh)
        session.live_sample.connect(self._on_live_sample)
        session.job_result.connect(self._on_job_result)
        session.job_finished.connect(self._on_job_finished)
        self._refresh()

    # -- Live -----------------------------------------------------------------
    def _build_live(self):
        chart = _Chart(2)
        self._live_chart = chart
        ax_angle, ax_turns = chart.axes
        chart.style(ax_angle, "Angle", "Sample", "Angle (°)")
        chart.style(ax_turns, "Turn count", "Sample", "Turns")
        ax_angle.set_ylim(0, 360)
        (self._angle_line,) = ax_angle.plot(
            [], [], color=DATAVIZ_1, linewidth=2, solid_capstyle="round"
        )
        (self._turns_line,) = ax_turns.plot(
            [], [], color=DATAVIZ_2, linewidth=2, solid_capstyle="round"
        )
        chart.draw()

        self._uri_field = HdsInputField(
            label="IIO context URI",
            placeholder=core.DEFAULT_URI,
            helper_text="For example serial:COM10,230400,8n1 or ip:192.168.97.40",
        )
        self._uri_field.setText(self._settings.value("uri", core.DEFAULT_URI))
        self._reversed_shaft = HdsCheckbox(
            "Reversed shaft",
            checked=self._settings.value("reversed_shaft", False, type=bool),
        )
        self._connect_btn = HdsButton("Connect", ButtonKind.PRIMARY, ButtonSize.MD)
        self._disconnect_btn = HdsButton(
            "Disconnect", ButtonKind.SECONDARY, ButtonSize.MD
        )
        self._reconnect_btn = HdsButton(
            "Reconnect", ButtonKind.SECONDARY, ButtonSize.MD
        )
        self._connect_btn.clicked.connect(self._on_connect)
        self._disconnect_btn.clicked.connect(lambda: self._session.disconnect())
        self._reconnect_btn.clicked.connect(lambda: self._session.reconnect())
        connection_card = _card(
            "Connection",
            self._uri_field,
            self._reversed_shaft,
            _group(
                self._connect_btn,
                self._disconnect_btn,
                self._reconnect_btn,
                horizontal=True,
            ),
        )

        self._interval_field = _number_field(
            "Buffer read interval (s)",
            LIVE_INTERVAL_S,
            f"Each read captures {RX_BUFFER_SIZE} buffered samples (rx()).",
        )
        self._start_btn = HdsButton("Start", ButtonKind.PRIMARY, ButtonSize.MD)
        self._stop_btn = HdsButton("Stop", ButtonKind.SECONDARY, ButtonSize.MD)
        self._start_btn.clicked.connect(self._on_start_live)
        self._stop_btn.clicked.connect(lambda: self._session.stop_live())
        monitoring_card = _card(
            "Monitoring",
            self._interval_field,
            _group(self._start_btn, self._stop_btn, horizontal=True),
        )

        self._readings = {}
        widgets = []
        for key, label in [
            ("angle", "Angle (°)"),
            ("turns", "Turn count"),
            ("abs_angle", "Absolute angle (°)"),
            # ("temp_c", "Temperature (°C)"),
            ("faults", "Fault register"),
        ]:
            field = HdsInputField(label=label)
            field.setEnabled(False)
            self._readings[key] = field
            widgets.append(field)
        readings_card = _card("Live readings", *widgets)

        self._board_tag = HdsTag("NOT CONNECTED", TagStatus.INFO)
        self._motor_tag = HdsTag("MOTOR UNKNOWN", TagStatus.INFO)
        self._fault_tag = HdsTag("FAULTS UNKNOWN", TagStatus.INFO)
        state_card = _card(
            "Device state", self._board_tag, self._motor_tag, self._fault_tag
        )

        return build_graph_and_controls_content(
            chart.canvas, [connection_card, monitoring_card, readings_card, state_card]
        )

    def _on_connect(self):
        uri = self._uri_field.text().strip()
        if not uri:
            self._uri_field.status = InputStatus.ERROR
            self._uri_field.setHelperText("Enter an IIO context URI.")
            return
        self._uri_field.status = InputStatus.NORMAL
        self._settings.setValue("uri", uri)
        self._settings.setValue("reversed_shaft", self._reversed_shaft.isChecked())
        self._session.connect(uri, self._reversed_shaft.isChecked())

    def _on_start_live(self):
        interval = _read_number(self._interval_field, float)
        if interval is None or interval <= 0:
            self._interval_field.status = InputStatus.ERROR
            self._interval_field.setHelperText("Enter a number greater than 0.")
            return
        for buf in self._live.values():
            buf.clear()
        self._session.start_live(interval)

    def _on_live_sample(self, s):
        self._live["angle"].extend(s["angle_samples"])
        self._live["turns"].extend(s["turns_samples"])
        x = np.arange(len(self._live["angle"]))
        self._angle_line.set_data(x, list(self._live["angle"]))
        self._turns_line.set_data(x, list(self._live["turns"]))
        for ax in self._live_chart.axes:
            ax.set_xlim(0, max(LIVE_WINDOW_SAMPLES, len(x)))
        ax_turns = self._live_chart.axes[1]
        ax_turns.relim()
        ax_turns.autoscale_view(scalex=False)
        self._live_chart.canvas.draw_idle()

        self._readings["angle"].setText(f"{s['angle']:.3f}")
        self._readings["turns"].setText(f"{s['turns']:.2f}")
        self._readings["abs_angle"].setText(f"{s['abs_angle']:.3f}")
        # self._readings["temp_c"].setText(f"{s['temp_c']:.2f}")
        self._readings["faults"].setText(f"0x{s['faults']:04X}")
        if s["faults"]:
            self._set_tag(
                self._fault_tag, f"FAULT 0x{s['faults']:04X}", TagStatus.ERROR
            )
        else:
            self._set_tag(self._fault_tag, "NO FAULTS", TagStatus.SUCCESS)

    # -- action domains ---------------------------------------------------------
    def _run_controls(self, key, label, needs_control_device, on_run):
        button = HdsButton(label, ButtonKind.PRIMARY, ButtonSize.MD)
        button.clicked.connect(on_run)
        blocked = HdsInlineMessage("", InlineMessageStatus.WARNING, full_width=True)
        self._run_buttons[key] = (button, needs_control_device)
        self._blocked_messages[key] = blocked
        return blocked, button

    def _build_calibration(self):
        chart = _Chart(3)
        self._cal_chart = chart
        self._draw_calibration()
        output = _output_box()
        self._outputs[CALIBRATION] = output

        self._cal_opts = {
            "use_factory": HdsCheckbox("Use factory correction"),
            "no_re_run": HdsCheckbox("Skip the verification run"),
            "no_calibrate": HdsCheckbox("Skip calibration (capture only)"),
            "zero_correction": HdsCheckbox(
                "Zero correction before running", checked=True
            ),
            "cw_steps": HdsCheckbox("Clockwise steps"),
        }
        self._cal_fields = {
            "full_step_angle": (_number_field("Full step angle (°)", 0.9), float),
            "samples_size": (_number_field("Samples", 256, "Power of 2"), int,),
            "cycles": (_number_field("Cycles", 11, "Full turns; a prime number"), int),
            "starting_turn": (_number_field("Starting turn", 12), int),
            "starting_angle": (_number_field("Starting angle (°)", 0.0), float),
        }
        blocked, run_btn = self._run_controls(
            CALIBRATION, "Run calibration", False, self._on_run_calibration
        )
        return build_graph_and_controls_content(
            chart.canvas,
            [
                blocked,
                _card(
                    "Calibration",
                    *self._cal_opts.values(),
                    description="Rotates the motor through full turns, captures"
                    " sensor angles, and writes harmonic correction"
                    " coefficients to the ADMT4000.",
                ),
                _card(
                    "Parameters", *(f for f, _ in self._cal_fields.values()), run_btn,
                ),
                _output_card(output),
            ],
        )

    def _on_run_calibration(self):
        values = {k: _read_number(f, kind) for k, (f, kind) in self._cal_fields.items()}
        if any(v is None for v in values.values()):
            return
        self._cal_results.clear()
        self._draw_calibration()
        self._outputs[CALIBRATION].clear()
        o = self._cal_opts
        self._session.run_job(
            CALIBRATION,
            core.run_calibration,
            (
                self._session.uri,
                o["use_factory"].isChecked(),
                o["no_re_run"].isChecked(),
                o["no_calibrate"].isChecked(),
                o["zero_correction"].isChecked(),
                values["full_step_angle"],
                values["samples_size"],
                values["cycles"],
                values["starting_turn"],
                values["starting_angle"],
                self._session.reversed_shaft,
                o["cw_steps"].isChecked(),
                False,  # plot: drawn here from on_result instead
            ),
            {"on_result": None},
        )

    def _draw_calibration(self):
        chart = self._cal_chart
        ax_err, ax_fft, ax_angles = chart.axes
        for ax in chart.axes:
            ax.clear()
        chart.style(ax_err, "Angle error", "Sample", "Error (°)")
        chart.style(ax_fft, "Angle error spectrum", "Harmonic bin", "Magnitude")
        chart.style(ax_angles, "Captured sensor angle", "Sample", "Angle (°)")
        pre = self._cal_results.get("pre")
        post = self._cal_results.get("post")
        series = [
            (pre, "angle_error", "error_mag", "Before calibration", DATAVIZ_1, "-"),
            (
                pre,
                "corrected_angle_error",
                "corrected_error_mag",
                "Predicted",
                DATAVIZ_3,
                "--",
            ),
            (post, "angle_error", "error_mag", "After calibration", DATAVIZ_2, "-"),
        ]
        for data, err_key, mag_key, label, color, style in series:
            if data is None or data.get(err_key) is None:
                continue
            ax_err.plot(
                data[err_key], color=color, linestyle=style, linewidth=1.5, label=label
            )
            ax_fft.semilogy(
                data[mag_key], color=color, linestyle=style, linewidth=1.5, label=label
            )
        for data, label, color in [
            (pre, "Calibration run", DATAVIZ_1),
            (post, "Verification run", DATAVIZ_2),
        ]:
            if data is not None:
                ax_angles.plot(
                    data["primary_angles"], color=color, linewidth=1.5, label=label
                )
        for ax in chart.axes:
            chart.legend(ax)
        chart.draw()

    def _build_magnetic_reset(self):
        chart = _Chart(2)
        self._mr_chart = chart
        self._draw_magnetic_reset()
        output = _output_box()
        self._outputs[MAGNETIC_RESET] = output

        self._mr_opts = {
            "run_sweep": HdsCheckbox("Run verification sweep", checked=True),
            "keep_dc_dc": HdsCheckbox("Keep DC-DC enabled after reset"),
            "log_to_file": HdsCheckbox("Save results to a CSV file"),
        }
        self._mr_fields = {
            "dc_dc_charge_time": (_number_field("DC-DC charge time (ms)", 300), int),
            "reset_duration": (_number_field("Reset pulse duration (ms)", 1), int),
            "starting_turn": (_number_field("Starting turn", 35), int),
            "full_step_angle": (_number_field("Full step angle (°)", 0.9), float),
        }
        self._mr_result_tag = HdsTag("NOT RUN", TagStatus.INFO)
        blocked, run_btn = self._run_controls(
            MAGNETIC_RESET, "Run magnetic reset test", True, self._on_run_magnetic_reset
        )
        return build_graph_and_controls_content(
            chart.canvas,
            [
                blocked,
                _card(
                    "Magnetic reset",
                    *self._mr_opts.values(),
                    description="Pulses the reset coil to clear the turn count,"
                    " then sweeps quarter turns to verify counting.",
                ),
                _card(
                    "Parameters", *(f for f, _ in self._mr_fields.values()), run_btn,
                ),
                _card("Result", self._mr_result_tag),
                _output_card(output),
            ],
        )

    def _on_run_magnetic_reset(self):
        values = {k: _read_number(f, kind) for k, (f, kind) in self._mr_fields.items()}
        if any(v is None for v in values.values()):
            return
        self._mr_steps.clear()
        self._draw_magnetic_reset()
        self._outputs[MAGNETIC_RESET].clear()
        self._set_tag(self._mr_result_tag, "RUNNING", TagStatus.INFO)
        o = self._mr_opts
        self._session.run_job(
            MAGNETIC_RESET,
            core.run_magnetic_reset,
            (
                self._session.uri,
                o["run_sweep"].isChecked(),
                False,  # plot: drawn here from on_result instead
                values["dc_dc_charge_time"],
                values["reset_duration"],
                not o["keep_dc_dc"].isChecked(),
                values["starting_turn"],
                self._session.reversed_shaft,
                values["full_step_angle"],
                o["log_to_file"].isChecked(),
            ),
            {"on_result": None},
            needs_control_device=True,
        )

    def _draw_magnetic_reset(self):
        chart = self._mr_chart
        ax_turns, ax_abs = chart.axes
        for ax in chart.axes:
            ax.clear()
        chart.style(ax_turns, "Turn count per step", "Step", "Turns")
        chart.style(ax_abs, "Absolute angle per step", "Step", "Angle (°)")
        steps = self._mr_steps
        ok = [(i, s) for i, s in enumerate(steps) if not s["fault"]]
        bad = [(i, s) for i, s in enumerate(steps) if s["fault"]]
        for ax, key in [(ax_turns, "turns"), (ax_abs, "absolute_angle")]:
            if ok:
                ax.plot(
                    [i for i, _ in ok],
                    [s[key] for _, s in ok],
                    linestyle="none",
                    marker="o",
                    markersize=4,
                    color=DATAVIZ_1,
                    label="No fault",
                )
            if bad:
                # Faults: a different marker AND the danger color, so they
                # don't rely on color alone.
                ax.plot(
                    [i for i, _ in bad],
                    [s[key] for _, s in bad],
                    linestyle="none",
                    marker="x",
                    markersize=7,
                    color=tokens.SYS_DANGER_DEFAULT,
                    label="Fault",
                )
            chart.legend(ax)
        chart.draw()

    def _build_motor_move(self):
        chart = _Chart(1)
        self._motor_chart = chart
        self._draw_motor_move()
        output = _output_box()
        self._outputs[MOTOR_MOVE] = output

        self._ccw_radio = HdsRadioButton("Counter-clockwise", checked=True)
        self._cw_radio = HdsRadioButton("Clockwise")
        group = QButtonGroup(self._ccw_radio)
        group.addButton(self._ccw_radio)
        group.addButton(self._cw_radio)
        blocked, run_btn = self._run_controls(
            MOTOR_MOVE, "Run motor move", False, self._on_run_motor_move
        )
        return build_graph_and_controls_content(
            chart.canvas,
            [
                blocked,
                _card(
                    "Motor move",
                    self._ccw_radio,
                    self._cw_radio,
                    run_btn,
                    description="Moves the TMC5240 through a short sequence of"
                    " absolute and relative positions.",
                ),
                _output_card(output),
            ],
        )

    def _on_run_motor_move(self):
        self._motor_positions.clear()
        self._draw_motor_move()
        self._outputs[MOTOR_MOVE].clear()
        direction = 1 if self._cw_radio.isChecked() else -1
        self._session.run_job(
            MOTOR_MOVE,
            core.run_tmc5240_basic,
            (self._session.uri, direction),
            {"on_result": None},
        )

    def _draw_motor_move(self):
        chart = self._motor_chart
        (ax,) = chart.axes
        ax.clear()
        chart.style(ax, "Motor position", "Sample (0.1 s)", "Position (°)")
        if self._motor_positions:
            ax.plot(
                self._motor_positions,
                color=DATAVIZ_1,
                linewidth=2,
                solid_capstyle="round",
            )
        chart.draw()

    def _build_powerdown(self):
        output = _output_box()
        self._outputs[POWERDOWN] = output
        self._pd_cw_steps = HdsCheckbox("Clockwise steps")
        blocked, run_btn = self._run_controls(
            POWERDOWN, "Run power-down test", True, self._on_run_powerdown
        )
        return build_graph_and_controls_content(
            output,
            [
                blocked,
                _card(
                    "Power-down",
                    self._pd_cw_steps,
                    run_btn,
                    description="Turns the ADMT4000 off, rotates the shaft, and"
                    " checks that the turn count was kept without power.",
                ),
            ],
        )

    def _on_run_powerdown(self):
        self._outputs[POWERDOWN].clear()
        self._session.run_job(
            POWERDOWN,
            core.run_true_powerdown,
            (
                self._session.uri,
                self._session.reversed_shaft,
                self._pd_cw_steps.isChecked(),
            ),
            {},
            needs_control_device=True,
        )

    # -- job signals --------------------------------------------------------------
    def _on_output_line(self, key, line):
        self._outputs[key].appendPlainText(line)
        if key == MAGNETIC_RESET and line.strip() in ("PASSED", "FAILED"):
            passed = line.strip() == "PASSED"
            self._set_tag(
                self._mr_result_tag,
                line.strip(),
                TagStatus.SUCCESS if passed else TagStatus.ERROR,
            )

    def _on_job_result(self, key, data):
        if key == CALIBRATION:
            self._cal_results[data["phase"]] = data
            self._draw_calibration()
        elif key == MAGNETIC_RESET:
            self._mr_steps.append(data)
            self._draw_magnetic_reset()
        elif key == MOTOR_MOVE:
            self._motor_positions.append(float(data))
            self._draw_motor_move()

    def _on_job_finished(self, key, ok):
        if key == MAGNETIC_RESET and not ok:
            self._set_tag(self._mr_result_tag, "ERROR", TagStatus.ERROR)

    # -- state ----------------------------------------------------------------------
    @staticmethod
    def _set_tag(tag, text, status):
        tag.setText(text)
        tag.status = status

    def _refresh(self):
        s = self._session
        connected = s.connected
        if s.connecting:
            self.set_connection_status(False, "Connecting...")
            self._set_tag(self._board_tag, "CONNECTING", TagStatus.INFO)
        elif connected:
            self.set_connection_status(True, f"Connected ({s.uri})")
            self._set_tag(self._board_tag, "CONNECTED", TagStatus.SUCCESS)
        else:
            self.set_connection_status(False, "Not connected")
            self._set_tag(self._board_tag, "NOT CONNECTED", TagStatus.ERROR)

        if connected:
            if s.has_motor:
                self._set_tag(self._motor_tag, "TMC5240 FOUND", TagStatus.SUCCESS)
            else:
                self._set_tag(self._motor_tag, "NO MOTOR", TagStatus.WARNING)
        else:
            self._set_tag(self._motor_tag, "MOTOR UNKNOWN", TagStatus.INFO)
            self._set_tag(self._fault_tag, "FAULTS UNKNOWN", TagStatus.INFO)

        idle = not s.busy
        self._uri_field.setEnabled(not connected and idle)
        self._reversed_shaft.setEnabled(not connected and idle)
        self._connect_btn.setEnabled(not connected and idle)
        self._disconnect_btn.setEnabled(connected and idle)
        self._reconnect_btn.setVisible(connected and s.rx_started)
        self._reconnect_btn.setEnabled(idle)
        self._start_btn.setEnabled(connected and idle and not s.live_running)
        self._stop_btn.setEnabled(s.live_running)
        self._interval_field.setEnabled(not s.live_running)

        for key, (button, needs_control_device) in self._run_buttons.items():
            reason = s.action_blocker(needs_control_device)
            button.setEnabled(reason is None)
            message = self._blocked_messages[key]
            message.setVisible(reason is not None)
            if reason is not None:
                message.setText(reason)

    def closeEvent(self, event):  # noqa: N802
        if self._session.job is not None:
            answer = QMessageBox.question(
                self,
                "Action still running",
                f"{JOB_TITLES[self._session.job]} is still running and can't"
                " be cancelled. Close anyway? The board may be left mid-move.",
            )
            if answer != QMessageBox.StandardButton.Yes:
                event.ignore()
                return
        self._session.shutdown()
        super().closeEvent(event)


def main():
    app = QApplication(sys.argv)
    session = DeviceSession()
    window = Admt4000Window(session)
    window.resize(1400, 900)
    window.show()
    sys.exit(app.exec())


if __name__ == "__main__":
    main()
