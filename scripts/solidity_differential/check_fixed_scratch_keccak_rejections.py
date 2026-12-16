"""Positive control and located rejections for byte-level scratch `keccak256`.

Each case is imported on its own (solc 0.8.34, via-IR and legacy). The positive
control must elaborate and leave an olean; each near miss must fail with the exact
`solidity-import:unsupported` diagnostic and the scratch-space message and leave no
olean: an unwritten byte in `[off, off + size)`, a range past `0x40`, and an
`mstore8` that is only written in an `if` branch or a `switch` arm.
"""
import argparse
import hashlib
import json
from pathlib import Path
import subprocess
import tempfile

MESSAGE = ('keccak256 requires scratch-space words 0x00..0x3f to be written in the same Yul block')

# name, body of `f`, expected: None (positive control) or the diagnostic message.
CASES = [
    ('positive-create1', '''
            mstore(0x14, address())
            mstore(0x00, 0xd694)
            mstore8(0x34, 0x01)
            digest := keccak256(0x1e, 0x17)
''', None),
    ('positive-subrange', '''
            mstore(0x00, a)
            mstore(0x1f, b)
            mstore8(0x3f, 0x5a)
            digest := keccak256(0x07, 0x2c)
''', None),
    ('missing-mstore8', '''
            mstore(0x14, address())
            mstore(0x00, 0xd694)
            digest := keccak256(0x1e, 0x17)
''', MESSAGE),
    ('range-one-byte-past', '''
            mstore(0x14, address())
            mstore(0x00, 0xd694)
            mstore8(0x34, 0x01)
            digest := keccak256(0x1e, 0x18)
''', MESSAGE),
    ('off-plus-size-over-scratch', '''
            mstore(0x00, a)
            mstore(0x20, b)
            digest := keccak256(0x1e, 0x23)
''', MESSAGE),
    ('if-branch-only-mstore8', '''
            mstore(0x14, address())
            mstore(0x00, 0xd694)
            if cond {
                mstore8(0x34, 0x01)
            }
            digest := keccak256(0x1e, 0x17)
''', MESSAGE),
    ('switch-arms-only-mstore8', '''
            mstore(0x14, address())
            mstore(0x00, 0xd694)
            switch sel
            case 0 {
                mstore8(0x34, 0x01)
            }
            default {
                mstore8(0x34, 0x01)
            }
            digest := keccak256(0x1e, 0x17)
''', MESSAGE),
]

PIPELINES = {'via-ir': 'true', 'legacy': 'false'}

SOURCE = ('// SPDX-License-Identifier: MIT\npragma solidity 0.8.34;\n\n'
          'contract Fixture {\n'
          '    function f(bool cond, uint256 sel, bytes32 a, bytes32 b)\n'
          '        external\n'
          '        view\n'
          '        returns (bytes32 digest)\n'
          '    {\n'
          '        assembly ("memory-safe") {\n'
          'BODY\n'
          '        }\n'
          '    }\n'
          '}\n')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--only')
    parser.add_argument('--pipeline', action='append', choices=sorted(PIPELINES))
    parser.add_argument('--output', type=Path)
    args = parser.parse_args()
    root = Path.cwd()
    output = (args.output.resolve() if args.output else
              Path(tempfile.mkdtemp(prefix='fixed-scratch-keccak-rejections-',
                                    dir=root / '.lake')))
    output.mkdir(parents=True, exist_ok=True)
    results = []
    for pipeline in args.pipeline or sorted(PIPELINES):
        for name, body, expected in CASES:
            if args.only and args.only != name:
                continue
            text = SOURCE.replace('BODY\n', body.lstrip('\n'))
            directory = output / pipeline / name
            directory.mkdir(parents=True)
            (directory / 'Fixture.sol').write_text(text)
            driver = directory / 'Check.lean'
            driver.write_text(f'''import Compiler.SolidityImport.Import
solidity_import tested from "{directory}" entry "Fixture.sol"
  using {{ evmVersion := "osaka", viaIR := {PIPELINES[pipeline]},
           optimizerRuns := some 466, bytecodeHash := "none" }}
  contract Fixture
  function f(bool,uint256,bytes32,bytes32)
''')
            artifact = directory / 'Check.olean'
            result = subprocess.run(['lake', 'env', 'lean', str(driver), '-o', str(artifact)],
                                    cwd=root, text=True, capture_output=True, timeout=900)
            log = result.stdout + result.stderr
            (directory / 'check.log').write_text(log)
            diagnostic = None
            if expected is None:
                if result.returncode or not artifact.exists():
                    raise SystemExit(f'{pipeline}/{name}: positive control failed\n{log}')
            else:
                diagnostic = ('YulFunctionCall: [solidity-import:unsupported] ' + expected)
                located = 'Fixture.sol:' in log
                if (result.returncode == 0 or artifact.exists() or diagnostic not in log
                        or not located):
                    raise SystemExit(f'{pipeline}/{name}: expected located rejection '
                                     f'{diagnostic!r}; located={located}\n{log}')
            results.append({'pipeline': pipeline, 'case': name, 'diagnostic': diagnostic,
                            'sourceSha256': hashlib.sha256(text.encode()).hexdigest()})
            (output / 'results.json').write_text(json.dumps(results, indent=2) + '\n')
            print(f'pass fixed-scratch-keccak-rejections-{pipeline}-{name}', flush=True)
    print(f'fixed scratch keccak rejections passed: {output}')


if __name__ == '__main__':
    main()
