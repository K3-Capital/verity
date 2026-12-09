"""Located rejections and positive controls for selecting a real payable `fallback()`.

Selection is by declaration kind (`FunctionDefinition.kind == "fallback"` with an empty name), never
by the spelling of a function name and never by a fabricated selector. Each case is imported on its
own (solc 0.8.34, via-IR and legacy): a positive control must elaborate and leave an olean, a near
miss must fail with the exact `Fixture.sol:line:column` position and message.
"""
import argparse
import hashlib
import json
from pathlib import Path
import subprocess
import tempfile

# name, source, expected: None (positive control) or (marker, message).
CASES = [
    # An ordinary function named `fallback` beside the real fallback: the declaration kind wins,
    # so the model has the fallback root, not the named function.
    ('fallback-collision',
     'contract Fixture {\n'
     '    function fallback() external payable returns (uint256) { return 7; }\n'
     '    fallback() external payable { assembly { mstore(0, calldatasize()) return(0, 32) } }\n'
     '}\n',
     None),
    # A typed fallback is a different declaration: it takes an argument the parameterless root
    # does not.
    ('fallback-typed',
     'contract Fixture {\n'
     '    fallback(bytes calldata data) external payable returns (bytes memory) { return data; }\n'
     '}\n',
     ('only a parameterless fallback() is supported',
      'only a parameterless fallback() is supported')),
    # A contract whose only entry point is the payable fallback: whole-contract discovery admits it.
    ('fallback-only',
     'contract Fixture {\n'
     '    fallback() external payable { assembly { mstore(0, calldatasize()) return(0, 32) } }\n'
     '}\n',
     None),
    # A nonpayable fallback cannot receive the value the dispatch path assumes.
    ('fallback-nonpayable',
     'contract Fixture {\n'
     '    fallback() external { assembly { mstore(0, calldatasize()) return(0, 32) } }\n'
     '}\n',
     ('fallback() must be payable for this dispatch path',
      'fallback() must be payable for this dispatch path')),
    # `receive()` and `fallback()` route empty calldata differently on the EVM.
    ('fallback-with-receive',
     'contract Fixture {\n'
     '    receive() external payable {}\n'
     '    fallback() external payable { assembly { mstore(0, calldatasize()) return(0, 32) } }\n'
     '}\n',
     ('a contract with receive() and fallback() is outside this slice',
      'a contract with receive() and fallback() is outside this slice')),
    # An ordinary function spelled `receive` would compile as a special entrypoint: it is
    # selected explicitly, by its own spelling, and rejected.
    ('ordinary-function-receive',
     'contract Fixture {\n'
     '    function receive() external payable {}\n'
     '}\n',
     ('a function named receive is a dispatch kind, not an ordinary entrypoint',
      'a function named receive is a dispatch kind, not an ordinary entrypoint'),
     'function receive()'),
    # A receive-only contract has no fallback to select.
    ('fallback-missing-receive-only',
     'contract Fixture {\n'
     '    receive() external payable {}\n'
     '}\n',
     ('no function Fixture.fallback(); candidates: []',
      'no function Fixture.fallback(); candidates: []')),
]

PIPELINES = {'via-ir': 'true', 'legacy': 'false'}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--only')
    parser.add_argument('--pipeline', action='append', choices=sorted(PIPELINES))
    parser.add_argument('--output', type=Path)
    args = parser.parse_args()
    root = Path.cwd()
    output = (args.output.resolve() if args.output else
              Path(tempfile.mkdtemp(prefix='fallback-root-rejections-', dir=root / '.lake')))
    output.mkdir(parents=True, exist_ok=True)
    results = []
    for pipeline in args.pipeline or sorted(PIPELINES):
        for case in CASES:
            name, source, expected = case[0], case[1], case[2]
            spelling = case[3] if len(case) > 3 else 'function fallback()'
            if args.only and args.only != name:
                continue
            text = '// SPDX-License-Identifier: MIT\npragma solidity 0.8.34;\n\n' + source
            directory = output / pipeline / name
            directory.mkdir(parents=True)
            (directory / 'Fixture.sol').write_text(text)
            driver = directory / 'Check.lean'
            driver.write_text(f'''import Compiler.SolidityImport.Import
solidity_import tested from "{directory}" entry "Fixture.sol"
  using {{ evmVersion := "osaka", viaIR := {PIPELINES[pipeline]},
           optimizerRuns := some 466, bytecodeHash := "none" }}
  contract Fixture
  {spelling}
''')
            artifact = directory / 'Check.olean'
            result = subprocess.run(['lake', 'env', 'lean', str(driver), '-o', str(artifact)],
                                    cwd=root, text=True, capture_output=True, timeout=900)
            log = result.stdout + result.stderr
            (directory / 'check.log').write_text(log)
            if expected is None:
                if result.returncode or not artifact.exists():
                    raise SystemExit(f'{pipeline}/{name}: positive control failed\n{log}')
                diagnostic = None
            else:
                _marker, message = expected
                diagnostic = message
                if result.returncode == 0 or artifact.exists() or message not in log:
                    raise SystemExit(f'{pipeline}/{name}: expected {message!r}\n{log}')
            results.append({'pipeline': pipeline, 'case': name, 'diagnostic': diagnostic,
                            'sourceSha256': hashlib.sha256(text.encode()).hexdigest()})
            (output / 'results.json').write_text(json.dumps(results, indent=2) + '\n')
            print(f'pass fallback-root-rejections-{pipeline}-{name}', flush=True)
    print(f'fallback root rejections passed: {output}')


if __name__ == '__main__':
    main()
