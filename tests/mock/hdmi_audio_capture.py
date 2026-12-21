# SPDX-License-Identifier: MIT
"""Compare fixed host-model expectations with active stereo, never write hardware."""
from pathlib import Path
import json
import sys

FIELDS = {
    'DCCG_AUDIO_DTO_SOURCE': 0x16b, 'DCCG_AUDIO_DTO0_PHASE': 0x16c,
    'DCCG_AUDIO_DTO0_MODULE': 0x16d, 'DIG3_AFMT_CNTL': 0x5870, 'AFMT3_AFMT_MEM_PWR': 0x5847,
    'AFMT3_AFMT_60958_0': 0x5838, 'AFMT3_AFMT_60958_1': 0x5839, 'AFMT3_AFMT_60958_2': 0x583f,
    'AFMT3_AFMT_AUDIO_SRC_CONTROL': 0x5845, 'AFMT3_AFMT_AUDIO_PACKET_CONTROL2': 0x5835,
    'DIG3_HDMI_AUDIO_PACKET_CONTROL': 0x5856, 'DIG3_HDMI_ACR_32_0': 0x5868,
    'DIG3_HDMI_ACR_32_1': 0x5869, 'DIG3_HDMI_ACR_44_0': 0x586a, 'DIG3_HDMI_ACR_44_1': 0x586b,
    'DIG3_HDMI_ACR_48_0': 0x586c, 'DIG3_HDMI_ACR_48_1': 0x586d,
    'DIG3_HDMI_ACR_PACKET_CONTROL': 0x5857, 'DIG3_HDMI_INFOFRAME_CONTROL1': 0x585a,
    'DIG3_HDMI_INFOFRAME_CONTROL0': 0x5859, 'AFMT3_AFMT_AUDIO_PACKET_CONTROL': 0x5842,
}


def reference(report):
    mode = report['timing']
    if ((report['gpu'], report['display'], report['audio'], report['connector']) !=
            ('1002:747e', '30ae:67bf', '1002:ab30', 'HDMI-A-1') or
            report['heard'] is not True or report['nominal_hz'] != 100 or
            (mode['clock_khz'], mode['width'], mode['height'], mode['htotal'], mode['vtotal']) !=
            (410500, 2560, 1440, 2720, 1510)):
        raise ValueError('Wrong display, timing, or unconfirmed playback')
    for sample in [report['initial']] + report['playback']:
        if not sample['active']:
            continue
        stream = sample['streams']['pcm9p/sub0']
        pins = sample['eld']
        codec = sample['codec']['codec#0']
        if (list(sample['streams']) != ['pcm9p/sub0'] or stream['channels'] != '2' or
                stream['rate'].split()[0] != '48000' or pins['eld#0.3']['eld_valid'] != '1' or
                [p for p, v in pins.items() if v['monitor_present']=='1'] != ['eld#0.3'] or
                pins['eld#0.3']['connection_type'] != 'HDMI' or
                '0x08' not in codec['0x09'] or 'Converter: stream=1, channel=0' not in codec['0x08']):
            raise ValueError('Unexpected audio path')
        yield {addr: int(sample['registers'][name], 16) for name, addr in FIELDS.items()}


if __name__ == '__main__':
    files = sorted(Path(sys.argv[1]).glob('Lenovo-audio-100-*.json'))
    if len(files) != 2 or files[0].read_bytes() == files[1].read_bytes():
        raise ValueError('Two distinct captures required')
    samples = []
    for f in files:
        active = list(reference(json.loads(f.read_text())))
        if not active:
            raise ValueError('No active audio')
        samples.extend(active)
    if any(s != samples[0] for s in samples):
        raise ValueError('Inconsistent HDMI programming')
    print(f'{len(samples)} matching active stereo samples from two captures', file=sys.stderr)
    for addr, value in samples[0].items():
        print(f'{addr:x} {value:x}')
