% Title: 2 Dimensional Continuous Scan with limit switches (Stepper motor
% x-axis and piezo stage y-axis).
% Filename: scan.m
% Author: Ioan Assenov
%
% Description: This script moves the stages and records data
% from the photomultiplier tube. It scans along a given
% target width and height (in steps) while continuously collecting data.
%
% Program output: rawData.mat -> a cell array with the raw data from the
% photomultiplier tube organized by row.

clear; close all; clc; main; % Main function call

% Variables shared between main function and cleanup function.
global rawData currentRow TOTALROWS state; %#ok<*NUSED,*GVMIS>

% ------------------------- BEGIN MAIN FUNCTION ---------------------------
function main % Script wrapped in function for graceful interrupt handling
global rawData currentRow TOTALROWS state;
% --------------------------- Scan parameters -----------------------------
TOTALROWS = 50;    % Quantity of rows to scan (must be at least 1)
INCREMENT = 80;    % [steps] define distance moved between rows (approximate)
TARGET_WIDTH = 27; % [mm] Define distance along x to move before returning

HOMING_SPEED = -0.5;      % [mm/s]
FORWARD_SCAN_SPEED = 3;   % [mm/s]
REVERSE_SCAN_SPEED = -3;  % [mm/s]                                     
INIT_HOLD_TIME = 0;       % [s] Hold duration for controller to initialize (12s required on first run)

Z_WAVESHAPE = "SAWTOOTH"; % Can be SQUARE, SINE, or SAWTOOTH
Z_HIFREQ = 3000;    % [Hz] highest z-axis freq (Start at this frequency)
Z_HOLDFREQ = 2750;  % [Hz] lowest z-axis freq (End at this frequency and hold)
Z_DOWNSTEPDUR = 2; % [s] Duration of downsweep from hifreq to holdfreq
% -------------------------------------------------------------------------


% Control program
% State machine state definitions. State code numbers are arbitrary.
INITIALIZE = 100; HOMING = 110; ROWSCAN = 201; ROWRETURN = 210;
NEXTROW = 220; END = 990; STOP = 999; DEBUG = -100;

% Constants definition;
MM_TO_PULSE = 500;   % [pulse/mm] Based on ball screw lead and pulses/revolution of encoder
Y_CTRL_VOLTAGE = 1;  % [Volts] Control voltage for Y stage movements; Invert to reverse direction.
FORWARD = 1; REVERSE = 0; ENABLE = 0; DISABLE = 1; % Control pin values for stepper motor driving.

% Initialize empty image data cell array
rawData = cell(TOTALROWS, 1);

% Cleanup function to run upon script termination for graceful interrupt handling (ctrl+c)
c = onCleanup(@()cleanupFun);
% --------------------------- BEGIN DAQ SETUP -----------------------------
daqreset();
dqID = "Dev1"; % Oldham5 computer

% Pin definitions
pmtPin = "ai0";                % Photomultiplier tube input (data) pin
limswitchPin = "port0/line7";  % Limit switch input pin
yPin = "ao0";                  % Voltage control pin for y axis (channel B on KIM101)
zPin = "ao1";                  % Control voltage pin for Z-stage (goes into piezo driver)
dirPin = "port0/line1";
enaPin = "port0/line0";

inDQ = daq("ni");   % Initialize a DataAcquisition interface object for the INPUTS
inDQ.Rate = 1e6;    % Set rate [Hz] - 2e6 with OLDHAM5 and 250e3 with OLDHAM3
yDQ = daq("ni"); zDQ = daq("ni");  % Initialize a DataAcquisition interface object for the y and z axes
% Initialize DataAcquisition interface objects for x stepper direction, enable, & PWM pins.
pwmDQ = daq("ni"); dir = daq("ni"); ena = daq("ni");

addoutput(dir, dqID, dirPin, "Digital");
addoutput(ena, dqID, enaPin, "Digital");
pwm = addoutput(pwmDQ, dqID, "ctr0", "PulseGeneration");
pwm.DutyCycle = 0.5;
pwm.InitialDelay = 0;
pwm.Frequency = 500; % [Hz] Pulses per second. Initialization step
%17HS15-1504D-E1K motor has an encoder resolution of 1000 Pulses/rev (PPR)

addinput(inDQ, dqID, pmtPin, "Voltage");        % Create data input channel
addinput(inDQ, dqID, limswitchPin, "Digital");  % Input channel for limit switch (digital)

addoutput(yDQ, dqID, yPin, "Voltage");          % Output channel for y axis.
addoutput(zDQ, dqID, zPin, "Voltage");          % Output channel for z axis.
% ---------------------------- END DAQ SETUP ------------------------------

% --------------------------- BEGIN CONTROL LOOP --------------------------
try
    state = INITIALIZE; % Assign INITIALIZE state (Assign DEBUG to enter debug case)
    fprintf("Commencing %.1f second hold for controller initialization.\n", INIT_HOLD_TIME);
    
    while state ~= STOP
        pause(100e-9); % Infinitesimal pause to avoid loop binding
        switch state
            case INITIALIZE % Runs exactly once
                % Initialize controller and prepare for homing
                write(dir, REVERSE); % Set reverse direction
                write(ena, DISABLE); % Disable stepper motor
                write(yDQ, 0);       % Write 0 to stage controller
                start(pwmDQ, "continuous"); % Begin PWM control output to stepper
                pause(INIT_HOLD_TIME); % Pause for init time. 12 sec required on first run (KIM101 documentation).
                fprintf("Initialization hold completed, beginning homing.\n");
                state = HOMING; homing_time = tic;
                startRead(); % Start read for limit switch state during homing.
                xMove(HOMING_SPEED);
                pause(0.1); % Small pause for data to accumulate
                buffer = read(inDQ, "all", OutputFormat="Matrix"); % Initialize the data buffer

            case HOMING
                new_data = read(inDQ, "all", OutputFormat="Matrix");
                buffer = [buffer; new_data]; % Continuous data for limswitch detection
                limswitchState = buffer(end, 2);
                if limswitchState == 1
                    xMove(0);
                    fprintf("Homing completed in %.2f seconds, beginning scan of %i rows.\n", toc(homing_time), TOTALROWS);
                    totalscan_time = tic; % Begin master scan stopwatch
                    state = ROWSCAN; rowscan_time = tic;
                    totalrow_time = tic; % Begin timer for total row scan duration
                    buffer = [];
                    currentRow = 1;
                    startRead();
                    xMove(FORWARD_SCAN_SPEED);
                    pause(1); % Give the motor some time to move off switch before resuming loop.
                end

            case ROWSCAN
                new_data = read(inDQ, "all", OutputFormat="Matrix");
                buffer = [buffer; new_data]; % Continuous data for limswitch detection and reflection data.
                if toc(rowscan_time) >= TARGET_WIDTH/FORWARD_SCAN_SPEED
                    xMove(0);
                    rawData{currentRow} = buffer;                  
                    state = ROWRETURN;
                    buffer = [];
                    xMove(REVERSE_SCAN_SPEED);
                    pause(1); % Give the stage some time to move off switch before resuming loop.
                end

            case ROWRETURN
                new_data = read(inDQ, "all", OutputFormat="Matrix");
                buffer = [buffer; new_data]; % Continuous data for limswitch detection
                limswitchState = buffer(end, 2);
                if limswitchState == 1
                    xMove(0);
                    state = NEXTROW;
                end

            case NEXTROW
                totalrow_time = toc(totalrow_time); % Stop total row stopwatch
                rows_remaining = TOTALROWS - currentRow;
                time_remaining = totalrow_time * rows_remaining;
                fprintf("Row %i/%i scanned in %.3f seconds. ~%im %is remaining.\n", ...
                    currentRow, TOTALROWS, totalrow_time, floor(time_remaining/60), int16(mod(time_remaining, 60)));
                if currentRow ~= TOTALROWS
                    currentRow = currentRow + 1; % Advance row tracker
                    yMoveSteps(INCREMENT); % Move the y stage for the next row
                    state = ROWSCAN; rowscan_time = tic;
                    totalrow_time = tic;
                    buffer = [];
                    startRead(); % Flush and restart DAQ for new row data.
                    xMove(FORWARD_SCAN_SPEED);
                    pause(1); % Give the stages some time to move off switch before resuming loop.
                    continue;
                end
                fprintf("All rows scanned.\n");
                state = END;

            case END
                xMove(0);
                daqreset(); % Reset DAQ
                state = STOP;
                % Display wrap up stats
                totalscan_time = toc(totalscan_time);
                fprintf("Scanned %d row(s) in %d min %.3f sec.\n", ...
                    currentRow, int16(totalscan_time/60), mod(totalscan_time, 60))
            
            case DEBUG
                % To enter the DEBUG case, assign the state manually.
                fprintf("Entered DEBUG state.\n")
                pause(INIT_HOLD_TIME);
                fprintf("Hold completed, moving Y.\n")
                yMoveSteps(50);
                fprintf("Y move completed, exiting.\n")
                xMove(0);
                state = STOP;

            otherwise
                error("Entered STOP prematurely or invalid state!");
        end
    end
catch err
    xMove(0);
    daqreset();
    fprintf("Error has caused the program to stop. Last program state: %i\n", state);
    rethrow(err);
end
% --------------------------- END CONTROL LOOP ----------------------------

% ----------------------- BEGIN FUNCTION DEFINITIONS ----------------------
function xMove(speed)
    if speed == 0 % halt stepper if speed is zero
        write(ena, DISABLE);
        return
    end
    pwm.Frequency = abs(speed) * MM_TO_PULSE;
    write(dir, FORWARD);
    if speed < 0 % Set reverse direction if speed is negative
        write(dir, REVERSE);
    end
    write(ena, ENABLE);
end

function yMoveSteps(steps)
% Move y axis given number of steps (approximately)
    write(yDQ, sign(steps)*Y_CTRL_VOLTAGE); % Volts to steps conversion factor is not exact.
    pause(abs(steps*Y_CTRL_VOLTAGE/76)); % Pause to move the approximate number of steps. Absolute value accounts for (-) voltages
    write(yDQ, 0);
end

function initZStage()
    amplitude = 10; % [V] Wave amplitude. Gain of piezo controller is 6
    rampupSignal = linspace(Z_HIFREQ, Z_HOLDFREQ, length(tDownsweep)); % Specify downsweep waveform
    holdSignalT = linspace(Z_HOLDFREQ, Z_HOLDFREQ, zDQ.Rate); % Specify hold waveform
    switch Z_WAVESHAPE
        case "SINE"
            fprintf("Sine waveform selected.\n");
            downsweep = amplitude*sin(2*pi*cumsum(rampupSignal)/fs); % Sine wave
            holdSignal = amplitude*sin(2*pi*cumsum(holdSignalT)/fs); % Sine wave
        case "SQUARE" 
            fprintf("Square waveform selected.\n");
            downsweep = sin(2*pi*cumsum(rampupSignal)/fs); % Sinus wave
            downsweep = duty_cycle(downsweep', 0.5, amplitude); % Square wave, 50% duty cycle (sinus wave definition required).
        case "SAWTOOTH"
            fprintf("Sawtooth waveform selected.\n");
            downsweep =  amplitude*sawtooth(2*pi*cumsum(rampupSignal)/fs, 1); % Sawtooth wave downsweep from high to low freq and hold low.
        otherwise
            error("Invalid waveform selected");
    end
    write(zDQ, downsweep);
    preload(zDQ, holdSignal);
    % TODO Figure out how to preload the hold (sustained) signal and then continuously
    % write it to zDQ. Anticipated challenge: aligning the final voltage of the
    % ramp-up signal with the sustained signal.

end

function startRead()
% Stop, flush, and then restart DAQ continuous input.
% Be aware this function takes a while to run (150ms) because of stop(dq).
% It is much faster to stop and flush than to run a huge read before data collection.
    stop(inDQ); flush(inDQ);
    start(inDQ, "continuous");
end
% ------------------------ END FUNCTION DEFINITIONS -----------------------
end
% --------------------------- END MAIN FUNCTION ---------------------------


% Define cleanup function for graceful handling of forceful interrupt (ctrl+c)
function cleanupFun()
    global rawData currentRow TOTALROWS state;
    daqreset();
    % Save collected data
    t = datetime;
    t.Format = 'yyyy-MM-dd''T''HHmm';
    warning('off', 'MATLAB:MKDIR:DirectoryExists'); mkdir scans % Make scans directory if not exist; suppress exist warning.
    filename = strcat("scans/","scan",string(t),".mat");

    if state ~= 999 % Add warning and flag to file if main exited on non-stop state.
        warning("Program terminated early in state " + state + " on row " + currentRow +"/" + TOTALROWS + "!")
        filename = strcat("scans/","INTERRUPTEDscan",string(t),".mat");
    end
    
    save(filename, "rawData");
    fprintf("Saved scan data to %s\n", filename);
end