from collections import deque
from pathlib import Path
import re, sys
source, target = map(Path, sys.argv[1:])
text = source.read_text(errors='replace').replace('\r\n', '\n').replace('\r', '\n')
lines = text.splitlines()
tail = deque(maxlen=20)
signals = deque(maxlen=12)
in_private_key = False
# Avoid treating compiler options such as -Wno-error as actual failures.
signal_rx = re.compile('(?i)(?:\\berror\\s*:|\\b(?:fatal|failed|cannot|no space|permission denied|not found|killed|exit code|segmentation|exception|unsupported|unable|timed out)\\b|checking whether .*version.*\\.{3}\\s*no\\b)')
token_patterns = [
    (re.compile(r'(?i)\b(gh[opurs]_[A-Za-z0-9_]{15,}|github_pat_[A-Za-z0-9_]{15,})\b'), '[REDACTED_TOKEN]'),
    (re.compile(r'(?i)\b(Bearer\s+)[A-Za-z0-9._~+/=-]+'), r'\1[REDACTED]'),
    (re.compile(r'(?i)(\b[\w.-]*(?:TOKEN|PASSWORD|PASSWD|SECRET|PRIVATE[_-]?KEY|API[_-]?KEY)[\w.-]*\s*[=:]\s*)[^\s,;]+'), r'\1[REDACTED]'),
    (re.compile(r'(?i)(https?://)[^/\s:@]+:[^/\s@]+@'), r'\1[REDACTED]@'),
    (re.compile(r'\bAKIA[0-9A-Z]{16}\b'), '[REDACTED_AWS_KEY]'),
]
def sanitize(line):
    line = re.sub(r'\x1b\[[0-?]*[ -/]*[@-~]', '', line)
    line = re.sub(r'[\x00-\x08\x0b-\x1f\x7f]', ' ', line)
    for pattern, replacement in token_patterns:
        line = pattern.sub(replacement, line)
    return line[:500]
for raw_line in lines:
    line = raw_line
    if in_private_key:
        if '-----END ' in line and 'PRIVATE KEY-----' in line:
            in_private_key = False
        continue
    if '-----BEGIN ' in line and 'PRIVATE KEY-----' in line:
        tail.append('[REDACTED PRIVATE KEY BLOCK]')
        in_private_key = True
        continue
    line = sanitize(line).replace('`', '\u02cb')
    if not line.strip():
        continue
    tail.append(line)
    if signal_rx.search(line):
        signals.append(line)
selected = []
for line in list(signals) + list(tail):
    if line not in selected:
        selected.append(line)
report = [f'[diagnostic] captured {len(text.encode())} bytes across {len(lines)} lines; showing redacted failure clues and tail.'] + selected[-32:]
target.write_text('\n'.join(report) + '\n')
