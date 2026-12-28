"""Synthesises every OUTLAWS sound with numpy, so there is nothing to license.  python3 tools/audio/synth.py"""
import os
import subprocess
import wave

import numpy as np

SR = 32000
OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', 'assets', 'audio')
rng = np.random.default_rng(7)


def save(name, x, peak=.8, ogg=False):
    x = np.asarray(x, float)
    x = x/np.abs(x).max()*peak
    p = os.path.join(OUT, name+'.wav')
    with wave.open(p, 'wb') as f:
        f.setnchannels(1), f.setsampwidth(2), f.setframerate(SR)
        f.writeframes((x*32767).astype('<i2').tobytes())
    if ogg:
        subprocess.run(['ffmpeg', '-y', '-loglevel', 'error', '-i', p, '-c:a', 'libvorbis', '-q:a', '4', p[:-3]+'ogg'], check=True)
        os.remove(p)


def noise(n, lo, hi, tilt=0.):
    """Band-limited noise that loops exactly (built in the frequency domain)."""
    f = np.fft.rfftfreq(n, 1/SR)
    m = 1/(1+(lo/np.maximum(f, 1))**6)/(1+(f/hi)**6)*np.maximum(f, 20.)**tilt
    y = np.fft.irfft(m*np.exp(2j*np.pi*rng.random(len(f))), n)
    return y/np.abs(y).max()


def engine(name, cyl, uneven, growl, bright):
    """Two seconds at 3000 rpm: 50 crank turns/s, 25 four-stroke cycles/s, so it loops on whole cycles."""
    n = 2*SR
    t = np.arange(n)/SR
    y = np.zeros(n)
    phase = np.linspace(0, 1, cyl, endpoint=False)+rng.normal(0, uneven, cyl)/cyl
    amp = 1+rng.normal(0, uneven*1.6, cyl)
    for p, a in zip(phase, amp):                 # each cylinder fires an exhaust pulse
        u = (t*25-p) % 1
        for f0, dec, g in ((growl, 26, 1.), (growl*2.3, 38, .55), (growl*4.9, 60, .30*bright), (growl*9.5, 90, .16*bright)):
            y += a*g*np.exp(-u/25*dec*cyl/4)*np.sin(2*np.pi*f0*u/25)
    y += .10*bright*noise(n, 400, 5000)*(1+.6*np.sin(2*np.pi*25*cyl*t))
    save(name, np.tanh(y/np.abs(y).max()*2.2))


def env(t, a, d):
    return np.minimum(t/a, 1)*np.exp(-t/d)


def music():
    """32 bars at 112 bpm: log-drum bass, shakers, soft pads."""
    bpm, bars = 112, 32
    beat = 60/bpm
    n = int(bars*4*beat*SR)
    y = np.zeros(n+SR)

    def add(at, s, g):
        i = int(at*SR)
        y[i:i+len(s)] += s[:max(0, len(y)-i)]*g
    t = np.arange(int(.5*SR))/SR
    kick = np.sin(2*np.pi*(46*t+34*(1-np.exp(-t*32))/32*4))*np.exp(-t*7)
    hat = noise(len(t), 6000, 14000)*np.exp(-t*60)
    shk = noise(len(t), 3500, 9000)*np.minimum(t/.03, 1)*np.exp(-t*28)
    clap = noise(len(t), 900, 5000)*np.exp(-t*18)
    roots = [0, 0, -4, -2, 0, 3, -4, -2]
    pat = [(0, 0), (.75, 0), (1.5, 7), (2.25, 0), (2.5, 12), (3.25, 10)]
    for b in range(bars):
        r = 41.2*2**(roots[b % 8]/12)*(1 if roots[b % 8] >= 0 else 1)
        t0 = b*4*beat
        full = b >= 4 and not 20 <= b < 22
        if full:
            for q in range(4):
                add(t0+q*beat, kick, 1.0)
            for q in (1, 3):
                add(t0+q*beat, clap, .30)
        for q in range(16):
            add(t0+q*beat/4, shk if q % 2 else hat, (.16 if q % 4 == 2 else .09)*(1 if b >= 2 else .5))
        if b >= 2:
            for q, s in pat if b % 4 != 3 else pat+[(3.5, 7), (3.75, 5)]:
                f = r*2**(s/12)
                w = np.sin(2*np.pi*(f*t+f*.9*(1-np.exp(-t*24))/24))
                add(t0+q*beat, np.tanh(w*2.2)*np.exp(-t*6.5)*np.minimum(t/.004, 1), .62)
        tp = np.arange(int(4*beat*SR))/SR
        pad = sum(np.sin(2*np.pi*r*4*2**(s/12)*tp*(1+dt)) for s in (0, 3, 7, 10) for dt in (-.0025, .0021))
        add(t0, pad*np.sin(np.pi*tp/tp[-1])**.6*(.7+.3*np.sin(2*np.pi*tp/beat)), .045)
        if b % 8 >= 4:
            for k, s in enumerate((12, 15, 19, 22, 19, 15)):
                f = r*4*2**(s/12)
                add(t0+k*beat*.75*.75, np.sin(2*np.pi*f*t+1.5*np.sin(2*np.pi*f*2*t)*np.exp(-t*14))*np.exp(-t*9), .10)
    y[:SR] += y[n:n+SR]
    save('music', np.tanh(y[:n]*.9), .85, ogg=True)


if __name__ == '__main__':
    os.makedirs(OUT, exist_ok=True)
    engine('engine_v8', 8, .16, 75, .7)
    engine('engine_six', 6, .04, 120, 1.0)
    engine('engine_v10', 10, .03, 165, 1.35)
    engine('engine_four', 4, .07, 95, 1.1)
    n = 2*SR
    t = np.arange(n)/SR
    save('skid', noise(n, 700, 2600)*(1+.35*noise(n, 3, 30))+.5*noise(n, 1050, 1250), .7)
    save('wind', noise(n, 120, 1400, -.5), .7)
    save('rain', noise(n, 900, 9000)+.4*noise(n, 200, 800), .6)
    save('nitro', noise(n, 1500, 9000)+.7*noise(n, 90, 260), .8)
    t = np.arange(int(.7*SR))/SR
    save('crash', noise(len(t), 60, 5000, -.45)*env(t, .002, .11)+.5*np.sin(2*np.pi*62*t)*env(t, .002, .08)+.3*noise(len(t), 2500, 7000)*env(t, .01, .2), .9)
    for nm, f, d in (('beep', 660, .16), ('go', 1320, .4), ('click', 880, .04)):
        t = np.arange(int(d*2.5*SR))/SR
        save(nm, (np.sin(2*np.pi*f*t)+.3*np.sin(4*np.pi*f*t))*env(t, .004, d/2.2), .5)
    t = np.arange(4*SR)/SR
    f = 950+350*np.sin(2*np.pi*t/2)
    save('siren', np.tanh(1.6*np.sin(2*np.pi*(950*t-350/np.pi*np.cos(np.pi*t)))), .5)
    music()
