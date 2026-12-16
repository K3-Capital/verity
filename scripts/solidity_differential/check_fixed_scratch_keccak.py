"""Three-route A/B/C differential campaign for byte-level scratch-space `keccak256`.

Compares solc 0.8.34 bytecode on Anvil, the imported Denote model, and the compiled
Verity Yul bytecode on Anvil across both the via-IR and legacy Solidity pipelines.
The fixture (`FixedScratchKeccak.sol`) covers unaligned `mstore`, `mstore8` and
literal `keccak256(off, size)` sub-ranges inside `0x00..0x3f`, including the exact
CREATE1 nonce-1 RLP derivation and byte-filled scratch words read back with `mload`.
"""
from __future__ import annotations

import argparse
import hashlib
from pathlib import Path
import random
import sys
import tempfile

from eth_abi import encode
from eth_utils import keccak

from .anvil import SequenceAdapter as EVM
from .denote import SequenceAdapter as Denote
from .engine import ROOT, SOLC, WORKSPACE, HarnessError, command, solc_compile, write_json
from .stateful import replay_three_routes, shrink_sequence

FIXTURE = Path('Contracts/SolidityImportSmoke/FixedScratchKeccak.sol')
DRIVER = Path('Contracts/SolidityImportSmoke/FixedScratchKeccakModel.lean')
CONTRACT = 'FixedScratchKeccakFixture'
SENDER = '0xf39fd6e51aad88f6f4ce6ab8827279cfffb92266'
DEPLOYED = '0x5fbdb2315678afecb367f032d93f642f64180aa3'
ANCHOR = 'from "Contracts/SolidityImportSmoke" entry "FixedScratchKeccak.sol"'
MASK = (1 << 256) - 1
# (model function name, canonical ABI signature, in model driver order)
ROOTS = (
    ('create1Digest', 'create1Digest()'),
    ('create1Address', 'create1Address()'),
    ('hashSubrange', 'hashSubrange(bytes32,bytes32,uint256)'),
    ('byteFilledScratch', 'byteFilledScratch(bytes32)'),
)
MINIMUM_TRANSACTIONS = 20


def words_of(encoded: bytes) -> list[int]:
    return [int.from_bytes(encoded[i:i + 32], 'big') for i in range(0, len(encoded), 32)]


def expected_hash_subrange(a: int, b: int, tail: int) -> tuple[int, int]:
    memory = bytearray(64)
    memory[0:32] = a.to_bytes(32, 'big')
    memory[31:63] = b.to_bytes(32, 'big')
    memory[63] = tail & 0xff
    return (int.from_bytes(keccak(bytes(memory[7:51])), 'big'),
            int.from_bytes(keccak(bytes(memory[30:64])), 'big'))


def transactions_for(count: int, seed: int) -> tuple[list[dict], list[tuple[str, list[int] | None]]]:
    rng = random.Random(seed)
    calls: list[dict] = []
    expectations: list[tuple[str, list[int] | None]] = []

    def add(function: str, signature: str, types: list[str], values: list,
            expected: list[int] | None = None) -> None:
        index = len(calls)
        selector = keccak(text=signature)[:4].hex()
        encoded = encode(types, values) if types else b''
        words = words_of(encoded)
        calls.append({
            'id': str(index),
            'function': function,
            'args': words,
            'sender': SENDER,
            'target': DEPLOYED,
            'data': '0x' + selector + encoded.hex(),
            'value': '0x0',
            'timestamp': 1000000100 + index,
            'blockNumber': 2 + index,
        })
        expectations.append(('ok_words', expected))

    create1 = int.from_bytes(keccak(b'\xd6\x94' + bytes.fromhex(DEPLOYED[2:]) + b'\x01'), 'big')
    add('create1Digest', 'create1Digest()', [], [], [create1])
    add('create1Address', 'create1Address()', [], [],
        [create1 & ((1 << 160) - 1)])

    boundary_subranges = [
        (0, 0, 0),
        (1, 2, 3),
        (MASK, MASK, 0xff),
        (0x000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f,
         0x1f1e1d1c1b1a191817161514131211100f0e0d0c0b0a090807060504030201,
         0x80),
    ]
    for a, b, tail in boundary_subranges:
        lower, upper = expected_hash_subrange(a, b, tail)
        add('hashSubrange', 'hashSubrange(bytes32,bytes32,uint256)',
            ['bytes32', 'bytes32', 'uint256'],
            [a.to_bytes(32, 'big'), b.to_bytes(32, 'big'), tail], [lower, upper])

    for v in (0, 1, MASK, 0x0102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f20):
        flipped = (~v) & MASK
        add('byteFilledScratch', 'byteFilledScratch(bytes32)', ['bytes32'],
            [v.to_bytes(32, 'big')],
            [v, flipped,
             int.from_bytes(keccak(v.to_bytes(32, 'big')), 'big'),
             int.from_bytes(keccak(flipped.to_bytes(32, 'big')), 'big')])

    while len(calls) < count:
        choice = rng.randrange(4)
        if choice == 0:
            add('create1Digest', 'create1Digest()', [], [])
        elif choice == 1:
            add('create1Address', 'create1Address()', [], [])
        elif choice == 2:
            a, b, tail = rng.getrandbits(256), rng.getrandbits(256), rng.getrandbits(8)
            lower, upper = expected_hash_subrange(a, b, tail)
            add('hashSubrange', 'hashSubrange(bytes32,bytes32,uint256)',
                ['bytes32', 'bytes32', 'uint256'],
                [a.to_bytes(32, 'big'), b.to_bytes(32, 'big'), tail], [lower, upper])
        else:
            v = rng.getrandbits(256)
            flipped = (~v) & MASK
            add('byteFilledScratch', 'byteFilledScratch(bytes32)', ['bytes32'],
                [v.to_bytes(32, 'big')],
                [v, flipped,
                 int.from_bytes(keccak(v.to_bytes(32, 'big')), 'big'),
                 int.from_bytes(keccak(flipped.to_bytes(32, 'big')), 'big')])
    return calls, expectations


def run(directory: Path, transactions: int, seed: int, shrink_attempts: int,
        via_ir: bool) -> tuple[int, dict]:
    directory.mkdir(parents=True, exist_ok=True)
    source = (ROOT / FIXTURE).read_text()
    template = (ROOT / DRIVER).read_text()
    (directory / 'Fixture.sol').write_text(source)
    if template.count(ANCHOR) != 1:
        raise HarnessError('nonunique imported source anchor')
    rendered_driver = template.replace(ANCHOR, f'from "{directory}" entry "Fixture.sol"')
    if not via_ir:
        if rendered_driver.count('viaIR := true') != 1:
            raise HarnessError('nonunique viaIR flag in model driver')
        rendered_driver = rendered_driver.replace('viaIR := true', 'viaIR := false')
    driver = directory / 'Driver.lean'
    driver.write_text(rendered_driver)

    settings = {
        'evmVersion': 'osaka',
        'optimizer': {'enabled': True, 'runs': 466},
        'metadata': {'bytecodeHash': 'none'},
        'outputSelection': {'*': {'*': [
            'evm.bytecode.object', 'evm.methodIdentifiers']}},
    }
    if via_ir:
        settings['viaIR'] = True
    compiled = solc_compile({
        'language': 'Solidity',
        'sources': {'Fixture.sol': {'content': source}},
        'settings': settings,
    }, directory, directory / 'solc-source', solc=SOLC)['contracts']['Fixture.sol'][CONTRACT]['evm']
    identifiers = compiled['methodIdentifiers']
    write_json(directory / 'selectors.json', [int(identifiers[sig], 16) for _, sig in ROOTS])
    command(['lake', 'env', 'lean', '--run', driver, 'compile', directory / 'selectors.json',
             directory / 'model.yul'], timeout=1800, log=directory / 'compile-model.log')
    generated = solc_compile({
        'language': 'Yul',
        'sources': {'Model.yul': {'content': (directory / 'model.yul').read_text()}},
        'settings': {'evmVersion': 'osaka', 'optimizer': {'enabled': True, 'runs': 466},
                     'outputSelection': {'*': {'*': ['evm.bytecode.object']}}},
    }, directory, directory / 'solc-model', solc=SOLC)['contracts']['Model.yul']
    if len(generated) != 1:
        raise HarnessError('expected exactly one compiled model object')
    code_source = '0x' + compiled['bytecode']['object']
    code_model = '0x' + next(iter(generated.values()))['evm']['bytecode']['object']
    calls, expectations = transactions_for(transactions, seed)
    write_json(directory / 'transactions.json', calls)
    adapters = {
        'source': EVM(directory / 'A', [code_source], []),
        'model': Denote(directory / 'B', driver, DEPLOYED, []),
        'compiled': EVM(directory / 'C', [code_model], []),
    }
    result = replay_three_routes(calls, adapters)
    report = {
        'transactions': calls,
        'observations': result['observations'],
        'divergences': result['divergences'],
        'seed': seed,
        'viaIR': via_ir,
        'sourceSha256': hashlib.sha256(source.encode()).hexdigest(),
        'driverSha256': hashlib.sha256(driver.read_bytes()).hexdigest(),
    }
    write_json(directory / 'campaign.json', report)
    if result['divergences']:
        reduced = shrink_sequence(
            calls, lambda txs: replay_three_routes(txs, adapters)['divergences'],
            max_attempts=shrink_attempts)
        write_json(directory / 'reduced.json', reduced)
        return 1, report
    rows = result['observations']['source']
    if {row['status'] for row in rows} != {'ok'}:
        raise HarnessError('campaign must exercise only successful scratch keccak calls')
    for index, (_, expected) in enumerate(expectations):
        row = rows[index]
        if row['status'] != 'ok':
            raise HarnessError(f'transaction {index} expected ok, saw {row["status"]}')
        if expected is None:
            continue
        data = row['data'][2:]
        words = [int.from_bytes(bytes.fromhex(data[i:i + 64]), 'big')
                 for i in range(0, len(data), 64)]
        if words != [w & MASK for w in expected]:
            raise HarnessError(f'transaction {index} source return {words} != {expected}')
    return 0, report


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--transactions', type=int, default=32)
    parser.add_argument('--seed', type=int, default=3166)
    parser.add_argument('--shrink-attempts', type=int, default=100)
    parser.add_argument('--no-via-ir', action='store_true',
                        help='compile the source fixture with the legacy pipeline')
    parser.add_argument('--output', type=Path)
    args = parser.parse_args()
    if args.transactions < MINIMUM_TRANSACTIONS:
        parser.error(f'at least {MINIMUM_TRANSACTIONS} transactions required')
    lake_tmp = WORKSPACE / '.lake'
    lake_tmp.mkdir(parents=True, exist_ok=True)
    output = (args.output.resolve() if args.output else
              Path(tempfile.mkdtemp(prefix='fixed-scratch-keccak-', dir=lake_tmp)).resolve())
    status, _ = run(output, args.transactions, args.seed, args.shrink_attempts,
                    not args.no_via_ir)
    if status != 0:
        print(f'fixed-scratch-keccak divergence; artifacts in {output}', file=sys.stderr)
        return status
    pipeline = 'legacy' if args.no_via_ir else 'viaIR'
    print(f'fixed-scratch-keccak A/B/C agree ({pipeline}, {args.transactions} '
          f'transactions): {output}')
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
