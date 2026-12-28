"""Police radio lines: espeak-ng voices through a band-limited, clipped, squelched channel.  python3 tools/audio/radio.py
Needs the espeak-ng command. Keep the ids in step with say() in scripts/police/police_dispatch.gd."""
import os
import subprocess
import tempfile
import wave

import numpy as np

from synth import OUT, SR, noise, rng, save  # noqa

LINES = {
    'engage': 'Unit in pursuit. Suspect is not stopping.', 'reacquired': 'Visual regained. Pursuit is back on.',
    'lost_visual': 'Lost visual. All units, check your sectors.', 'lost_suspect': 'Suspect is gone. Stand down.',
    'suv': 'Heavy interceptors are joining.', 'tactical': 'Tactical units en route.', 'unit_down': 'Unit down. Continue without us.',
    'box_in': 'Box them in. Bring it to a stop.', 'spikes': 'Deploying spikes.', 'spikes_hit': 'Spikes hit. Suspect is losing grip.',
    'roadblock': 'Roadblock ahead of the suspect.', 'rolling': 'Rolling roadblock is set.', 'slow': 'Suspect is slowing down.',
    'pit': 'Going for the pit.', 'busted': 'Suspect is in custody.',
    **{'heading_'+d: f'Suspect heading {d} at high speed.' for d in ('north', 'east', 'south', 'west')}}

if __name__ == '__main__':
    os.makedirs(os.path.join(OUT, 'radio'), exist_ok=True)
    for i, (k, text) in enumerate(LINES.items()):
        with tempfile.TemporaryDirectory() as d:
            p = os.path.join(d, 'a.wav')
            subprocess.run(['espeak-ng', '-v', ['en-gb', 'en-us', 'en-gb+f3', 'en-us+m3'][i % 4], '-s', '172', '-p', str(38+i*5 % 20), '-w', p, text], check=True)
            with wave.open(p) as f:
                sr = f.getframerate()
                x = np.frombuffer(f.readframes(f.getnframes()), '<i2')/32768
        x = np.interp(np.arange(int(len(x)*SR/sr))*sr/SR, np.arange(len(x)), x)
        F = np.fft.rfftfreq(len(x), 1/SR)
        x = np.fft.irfft(np.fft.rfft(x)/(1+(420/np.maximum(F, 1))**6)/(1+(F/2900)**8), len(x))
        x = np.tanh(x/np.abs(x).max()*3.2)*.7
        x += noise(len(x), 500, 3500)*.05
        squelch = noise(int(.11*SR), 900, 4200)*.45
        save('radio/'+k, np.concatenate([squelch, np.zeros(int(.03*SR)), x, squelch*np.linspace(1, .1, len(squelch))]), .6)
    t = np.arange(int(.42*SR))/SR
    save('blow_off', noise(len(t), 1800, 9000)*np.minimum(t/.006, 1)*np.exp(-t/.10)+.25*np.sin(2*np.pi*(2600*t-2400*t*t))*np.exp(-t/.09), .5)
