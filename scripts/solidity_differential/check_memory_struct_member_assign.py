"""Three-route A/B/C differential campaign for chained scalar member assignment on a
schema-backed root memory struct.

Compares solc 0.8.34 bytecode on Anvil, the imported Denote model, and the compiled
Verity Yul bytecode on Anvil across both the via-IR and legacy Solidity pipelines.
The fixture (`MemoryStructMemberAssign.sol`) exercises `storageField = cache.member = rhs;`
with simple, ternary and reverting (custom error and checked overflow) right-hand sides,
and reads the assigned member and storage field back afterwards.
"""
from __future__ import annotations

import argparse
import hashlib
from pathlib import Path
import random
import sys
import tempfile

from eth_abi import encode
from eth_utils import keccak, to_checksum_address

from .anvil import SequenceAdapter as EVM
from .denote import SequenceAdapter as Denote
from .engine import ROOT, SOLC, WORKSPACE, HarnessError, command, solc_compile, write_json
from .stateful import replay_three_routes, shrink_sequence

FIXTURE = Path('Contracts/SolidityImportSmoke/MemoryStructMemberAssign.sol')
DRIVER = Path('Contracts/SolidityImportSmoke/MemoryStructMemberAssignModel.lean')
CONTRACT = 'MemoryStructMemberAssignFixture'
SENDER = '0xf39fd6e51aad88f6f4ce6ab8827279cfffb92266'
DEPLOYED = '0x5fbdb2315678afecb367f032d93f642f64180aa3'
ANCHOR = 'from "Contracts/SolidityImportSmoke" entry "MemoryStructMemberAssign.sol"'
CACHE = '(uint256,uint256,address)'
MASK = (1 << 256) - 1
ROOTS = (
    ('increaseBorrow', f'increaseBorrow({CACHE},uint256)'),
    ('assignSimple', f'assignSimple({CACHE},uint256)'),
    ('assignTernary', f'assignTernary({CACHE},bool,uint256)'),
    ('assignAsset', f'assignAsset({CACHE},address)'),
    ('assignRevertingRhs', f'assignRevertingRhs({CACHE},uint256)'),
    ('assignThenRead', f'assignThenRead({CACHE},uint256,uint256)'),
    ('readAll', 'readAll()'),
)
MINIMUM_TRANSACTIONS = 24
PANIC_OVERFLOW = '0x4e487b71' + f'{0x11:064x}'
ERROR_SELECTOR = keccak(text='ExceedsCap(uint256)')[:4].hex()


def address_word(value: int) -> str:
    return to_checksum_address('0x' + format(value & ((1 << 160) - 1), '040x'))


def word(n: int) -> str:
    return '0x' + format(n & MASK, '064x')


def words_of(encoded: bytes) -> list[int]:
    return [int.from_bytes(encoded[i:i + 32], 'big') for i in range(0, len(encoded), 32)]


def transactions_for(count: int, seed: int):
    rng = random.Random(seed)
    calls: list[dict] = []
    expectations: list[tuple[str, int | list[int] | None]] = []
    addr_a, addr_b = 0x1111, 0x2222

    def add(function: str, signature: str, types: list[str], values: list,
            expected: tuple[str, int | list[int] | None]) -> None:
        index = len(calls)
        selector = keccak(text=signature)[:4].hex()
        encoded = encode(types, values) if types else b''
        calls.append({
            'id': str(index),
            'function': function,
            'args': words_of(encoded),
            'sender': SENDER,
            'target': DEPLOYED,
            'data': '0x' + selector + encoded.hex(),
            'value': '0x0',
            'timestamp': 1000000100 + index,
            'blockNumber': 2 + index,
        })
        expectations.append(expected)

    def cache(total: int, cash: int, asset: int) -> tuple[int, int, str]:
        return (total, cash, address_word(asset))

    add('increaseBorrow', f'increaseBorrow({CACHE},uint256)',
        [CACHE, 'uint256'], [cache(100, 5, addr_a), 23], ('ok_word', 123))
    add('readAll', 'readAll()', [], [], ('ok_words', [123, 0, 0]))
    add('assignSimple', f'assignSimple({CACHE},uint256)',
        [CACHE, 'uint256'], [cache(7, 9, addr_a), 456], ('ok_word', 912))
    add('readAll', 'readAll()', [], [], ('ok_words', [456, 0, 0]))
    add('assignTernary', f'assignTernary({CACHE},bool,uint256)',
        [CACHE, 'bool', 'uint256'], [cache(1, 2, addr_a), True, 77], ('ok_word', 154))
    add('readAll', 'readAll()', [], [], ('ok_words', [456, 77, 0]))
    add('assignTernary', f'assignTernary({CACHE},bool,uint256)',
        [CACHE, 'bool', 'uint256'], [cache(1, 2, addr_a), False, 77], ('ok_word', 156))
    add('readAll', 'readAll()', [], [], ('ok_words', [456, 78, 0]))
    add('assignAsset', f'assignAsset({CACHE},address)',
        [CACHE, 'address'], [cache(0, 0, addr_a), address_word(addr_b)],
        ('ok_word', addr_b))
    add('readAll', 'readAll()', [], [], ('ok_words', [456, 78, addr_b]))
    add('assignRevertingRhs', f'assignRevertingRhs({CACHE},uint256)',
        [CACHE, 'uint256'], [cache(900, 0, addr_b), 200],
        ('revert_prefix', '0x' + ERROR_SELECTOR))
    add('readAll', 'readAll()', [], [], ('ok_words', [456, 78, addr_b]))
    add('increaseBorrow', f'increaseBorrow({CACHE},uint256)',
        [CACHE, 'uint256'], [cache(MASK, 0, addr_b), 1],
        ('revert_prefix', PANIC_OVERFLOW))
    add('readAll', 'readAll()', [], [], ('ok_words', [456, 78, addr_b]))
    add('assignThenRead', f'assignThenRead({CACHE},uint256,uint256)',
        [CACHE, 'uint256', 'uint256'], [cache(0, 0, addr_a), 10, 5],
        ('ok_word', 90))
    add('readAll', 'readAll()', [], [], ('ok_words', [15, 25, addr_b]))

    while len(calls) < count:
        choice = rng.randrange(8)
        total = rng.choice([0, 1, 7, 100, 500, 900, 1000, rng.getrandbits(256)])
        cash = rng.choice([0, 1, 5, rng.getrandbits(64)])
        value = rng.choice([0, 1, 19, 200, 1000, rng.getrandbits(256)])
        asset = rng.choice([0, addr_a, addr_b, rng.getrandbits(160)])
        if choice == 0:
            add('increaseBorrow', f'increaseBorrow({CACHE},uint256)',
                [CACHE, 'uint256'], [cache(total, cash, asset), value], ('any', None))
        elif choice == 1:
            add('assignSimple', f'assignSimple({CACHE},uint256)',
                [CACHE, 'uint256'], [cache(total, cash, asset), value], ('any', None))
        elif choice == 2:
            add('assignTernary', f'assignTernary({CACHE},bool,uint256)',
                [CACHE, 'bool', 'uint256'],
                [cache(total, cash, asset), rng.randrange(2) == 1, value], ('any', None))
        elif choice == 3:
            add('assignAsset', f'assignAsset({CACHE},address)',
                [CACHE, 'address'], [cache(total, cash, asset), address_word(asset)],
                ('any', None))
        elif choice == 4:
            add('assignRevertingRhs', f'assignRevertingRhs({CACHE},uint256)',
                [CACHE, 'uint256'], [cache(total, cash, asset), value], ('any', None))
        elif choice == 5:
            second = rng.choice([0, 1, 10, rng.getrandbits(32)])
            add('assignThenRead', f'assignThenRead({CACHE},uint256,uint256)',
                [CACHE, 'uint256', 'uint256'], [cache(total, cash, asset), value, second],
                ('any', None))
        else:
            add('readAll', 'readAll()', [], [], ('any', None))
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
    statuses = {row['status'] for row in rows}
    if statuses != {'ok', 'revert'}:
        raise HarnessError(f'campaign must exercise both statuses, saw {sorted(statuses)}')
    for index, (kind, expected) in enumerate(expectations):
        row = rows[index]
        if kind == 'any':
            continue
        if kind == 'ok_word':
            if row['status'] != 'ok' or row['data'] != word(int(expected)):
                raise HarnessError(f'transaction {index} expected ok word {expected}, got '
                                   f'{row["status"]} {row["data"]}')
        elif kind == 'ok_words':
            data = row['data'][2:]
            got = [int.from_bytes(bytes.fromhex(data[i:i + 64]), 'big')
                   for i in range(0, len(data), 64)]
            if row['status'] != 'ok' or got != list(expected):
                raise HarnessError(f'transaction {index} expected ok words {expected}, got '
                                   f'{row["status"]} {got}')
        elif kind == 'revert_prefix':
            if row['status'] != 'revert' or not row['data'].startswith(expected):
                raise HarnessError(f'transaction {index} expected revert {expected}, got '
                                   f'{row["status"]} {row["data"]}')
    return 0, report


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--transactions', type=int, default=48)
    parser.add_argument('--seed', type=int, default=3167)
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
              Path(tempfile.mkdtemp(prefix='memory-struct-member-assign-',
                                    dir=lake_tmp)).resolve())
    status, _ = run(output, args.transactions, args.seed, args.shrink_attempts,
                    not args.no_via_ir)
    if status != 0:
        print(f'memory-struct-member-assign divergence; artifacts in {output}', file=sys.stderr)
        return status
    pipeline = 'legacy' if args.no_via_ir else 'viaIR'
    print(f'memory-struct-member-assign A/B/C agree ({pipeline}, {args.transactions} '
          f'transactions): {output}')
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
