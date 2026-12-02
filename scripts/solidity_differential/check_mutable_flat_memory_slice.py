"""Focused mutable flat `memory` struct slice: one local, one helper, one plain `=` write.

Gates the importer against the source outcomes on both solc 0.8.34 pipelines
(`writeDirect(19) == 12`, `writeStorageCopy(19) == 26` leaving `stored.a == 19`,
`readOnly(19) == 42`) and requires source EVM, Denote and the compiled model to agree on every
route, including the caller-visible mutation. Not registered in `suite.py`: this is the focused
slice checkpoint, not the full Commit 1 campaign.
"""
import argparse
import hashlib
from pathlib import Path
import shutil
import sys
import tempfile

from eth_abi import encode
from eth_utils import keccak

from .anvil import SequenceAdapter as EVM
from .denote import SequenceAdapter as Denote
from .engine import SOLC, HarnessError, command, solc_compile, write_json
from .stateful import replay_three_routes, validate_observation

FIXTURE = Path('Contracts/SolidityImportSmoke/MutableFlatMemorySlice.sol')
DRIVER = Path('Contracts/SolidityImportSmoke/MutableFlatMemorySliceModel.lean')
CONTRACT = 'MutableFlatMemorySlice'
ANCHOR = 'from "Contracts/SolidityImportSmoke" entry "MutableFlatMemorySlice.sol"'
SENDER = '0xf39fd6e51aad88f6f4ce6ab8827279cfffb92266'
SETTINGS = {'evmVersion': 'osaka', 'viaIR': True, 'optimizer': {'enabled': True, 'runs': 466},
            'metadata': {'bytecodeHash': 'none'}}
# (function, types, values, expected) with `None` for "no assertion beyond route agreement".
# Slots: 0 `total`, 1 `stored.a`, 2 `stored.b`.
PLAN = [
    ('writeDirect(uint256)', ['uint256'], [19], {'total': 12}),
    ('storedA()', [], [], {'returns': 0}),
    ('writeStorageCopy(uint256)', ['uint256'], [19], {'total': 26, 'storedA': 19}),
    ('storedA()', [], [], {'returns': 19}),
    ('readOnly(uint256)', ['uint256'], [19], {'total': 42}),
    # The same struct twice through two read-only parameters: 19 + 4 = 23.
    ('readBothRoot(uint256)', ['uint256'], [19], {'total': 23}),
    # Only the first argument is written; the repeated `p` formals only read: 5 + 23 = 28.
    ('writeOneRoot(uint256)', ['uint256'], [1], {'total': 28}),
    # A fresh temporary as the written argument leaves `q` at 1: 1 + 23 = 24.
    ('writeOneTemporary(uint256)', ['uint256'], [1], {'total': 24}),
    ('read()', [], [], {'returns': 24}),
]


def address(nonce):
    import rlp
    return '0x' + keccak(rlp.encode([bytes.fromhex(SENDER[2:]), nonce]))[-20:].hex()


def roots(template):
    found = [line.strip()[len('function '):].strip()
             for line in template.splitlines() if line.startswith('  function ')]
    if not found:
        raise HarnessError('model driver lists no imported roots')
    return found


def transactions_for(caller):
    calls = []
    for index, (function, types, values, _) in enumerate(PLAN):
        selector = keccak(text=function)[:4].hex()
        encoded = encode(types, values) if types else b''
        words = [int.from_bytes(encoded[i:i + 32], 'big') for i in range(0, len(encoded), 32)]
        calls.append({'id': str(index), 'function': function[:function.index('(')],
                      'args': words, 'sender': SENDER, 'target': caller,
                      'data': '0x' + selector + encoded.hex(), 'value': '0x0',
                      'timestamp': 1000000100 + index, 'blockNumber': 2 + index})
    return calls


def check_observations(observations, calls):
    """Assert the source outcomes and the caller-visible mutation on every route."""
    for route, rows in observations.items():
        for row, call, (function, _, _, expected) in zip(rows, calls, PLAN):
            if expected is None:
                continue
            if row['status'] != 'ok':
                raise HarnessError(f'{route}: {function} expected success')
            _, storage = validate_observation(row)
            def number(value):
                return int(value, 16) if isinstance(value, str) else int(value)
            slots = {}
            for (owner, slot), value in storage.items():
                slots[(number(owner), number(slot))] = number(value)
            caller = number(calls[0]['target'])
            if 'total' in expected:
                got = slots.get((caller, 0), 0)
                if got != expected['total']:
                    raise HarnessError(
                        f'{route}: {function} left total={got}, expected {expected["total"]}')
            if 'storedA' in expected:
                got = slots.get((caller, 1), 0)
                if got != expected['storedA']:
                    raise HarnessError(
                        f'{route}: {function} left stored.a={got}, expected {expected["storedA"]}')
            if 'returns' in expected:
                got = int(row['data'], 16) if row['data'] not in ('0x', '') else 0
                if got != expected['returns']:
                    raise HarnessError(
                        f'{route}: {function} returned {got}, expected {expected["returns"]}')


def campaign(directory, source, template, pipeline, solc=SOLC):
    directory = Path(directory).resolve()
    directory.mkdir(parents=True, exist_ok=True)
    (directory / 'Sequence.sol').write_text(source)
    if pipeline == 'legacy':
        template = template.replace('viaIR := true', 'viaIR := false')
        if 'viaIR := false' not in template:
            raise HarnessError('legacy pipeline needs a viaIR switch in the model driver')
    if template.count(ANCHOR) != 1:
        raise HarnessError('nonunique imported source anchor')
    driver = directory / 'Driver.lean'
    driver.write_text(template.replace(ANCHOR, f'from "{directory}" entry "Sequence.sol"'))
    settings = {**SETTINGS, 'viaIR': pipeline == 'via-ir'}
    compiled = solc_compile({
        'language': 'Solidity', 'sources': {'Sequence.sol': {'content': source}},
        'settings': {**settings, 'outputSelection': {'*': {'*': [
            'evm.bytecode.object', 'evm.deployedBytecode.object', 'evm.methodIdentifiers']}}},
    }, directory, directory / 'solc', solc=solc)['contracts']
    caller_contract = compiled['Sequence.sol'][CONTRACT]
    identifiers = caller_contract['evm']['methodIdentifiers']
    write_json(directory / 'selectors.json', [int(identifiers[s], 16) for s in roots(template)])
    command(['lake', 'env', 'lean', '--run', driver, 'compile', directory / 'selectors.json',
             directory / 'model.yul'], timeout=900, log=directory / 'compile.log')
    generated = solc_compile({
        'language': 'Yul', 'sources': {'Model.yul': {'content': (directory / 'model.yul').read_text()}},
        'settings': {'evmVersion': 'osaka', 'optimizer': {'enabled': True, 'runs': 466},
                     'outputSelection': {'*': {'*': ['evm.bytecode.object']}}},
    }, directory, directory / 'compiled-solc', solc=solc)['contracts']['Model.yul']
    if len(generated) != 1:
        raise HarnessError('expected exactly one compiled model object')
    caller_a = '0x' + caller_contract['evm']['bytecode']['object']
    caller_c = '0x' + next(iter(generated.values()))['evm']['bytecode']['object']
    caller = address(0)
    calls = transactions_for(caller)
    adapters = {'source': EVM(directory / 'A', [caller_a], []),
                'model': Denote(directory / 'B', driver, caller, []),
                'compiled': EVM(directory / 'C', [caller_c], [])}
    result = replay_three_routes(calls, adapters)
    report = {'pipeline': pipeline, 'transactions': calls,
              'observations': result['observations'], 'divergences': result['divergences'],
              'sourceSha256': hashlib.sha256(source.encode()).hexdigest(),
              'driverSha256': hashlib.sha256(driver.read_bytes()).hexdigest()}
    if result['divergences']:
        write_json(directory / 'campaign.json', report)
        return 1, report
    check_observations(result['observations'], calls)
    write_json(directory / 'campaign.json', report)
    return 0, report


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--output', type=Path)
    parser.add_argument('--pipeline', action='append', choices=('via-ir', 'legacy'))
    args = parser.parse_args()
    output = (args.output.resolve() if args.output else
              Path(tempfile.mkdtemp(prefix='mutable-flat-memory-slice-', dir='.lake')).resolve())
    if args.output is not None and output.exists():
        parser.error(f'refusing to reuse the existing output directory: {output}')
    output.mkdir(parents=True, exist_ok=args.output is None)
    source, template = FIXTURE.read_text(), DRIVER.read_text()
    results = {}
    for pipeline in args.pipeline or ('via-ir', 'legacy'):
        code, _ = campaign(output / pipeline, source, template, pipeline)
        if code:
            raise SystemExit(f'mutable flat memory slice divergence ({pipeline}): {output / pipeline}')
        results[pipeline] = 'A/B/C agree, source outcomes 12 / 26 / stored.a 19 / readOnly 42'
    write_json(output / 'summary.json', {'passed': True, 'pipelines': results,
        'scope': 'one local flat memory struct, one internal helper, one plain `=` member write; '
                 'storage copy and read-only controls'})
    print(f'mutable flat memory slice: {results}')
    return 0


if __name__ == '__main__':
    sys.exit(main())
