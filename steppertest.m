clc; clear;

daqreset();

global X_CTRL_VOLTAGE dq;
X_CTRL_VOLTAGE = 5;
daqreset();
dq = daq("ni");
dir = daq("ni");
ena = daq("ni");
pwmdq = daq("ni");
dq.Rate = 1e6;         % Set rate [Hz] - 2e6 with OLDHAM5 and 250e3 with OLDHAM3
dqID = "Dev1";           % (OLDHAM 5 Computer Alternative)

spdPin = "ao0";
dirPin = "port0/line1";
enaPin = "port0/line0";

addoutput(dq, dqID, spdPin, "Voltage");
addoutput(dir, dqID, dirPin, "Digital");
addoutput(ena, dqID, enaPin, "Digital");

pwm = addoutput(pwmdq, dqID, "ctr0", "PulseGeneration");
pwm.DutyCycle = 0.5;
pwm.InitialDelay = 0;
pwm.Frequency = 500; % [Hz] Pulses per second.
%17HS15-1504D-E1K motor has an encoder resolution of 1000 Pulses/rev (PPR)


write(dir, 0);
write(ena, 1); % Disable motor, write(ena, 0) to enable
start(pwmdq, "continuous");