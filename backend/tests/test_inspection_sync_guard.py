import uuid

import pytest
from fastapi import HTTPException

from inspection_sync_guard import assignment_id, form_id, receipt_id


def test_assignment_is_canonical_and_conflicting_links_are_rejected():
    key = uuid.uuid4()
    nested = {'data': {'assignment_id': str(key)}}
    assert assignment_id(nested, {'assignment_id': key.hex.upper()}) == key
    assert assignment_id({'assignment_id': '  '}) is None
    with pytest.raises(HTTPException) as conflict:
        assignment_id(nested, {'assignment_id': str(uuid.uuid4())})
    assert conflict.value.status_code == 409
    with pytest.raises(HTTPException) as invalid:
        assignment_id({'data': {'assignment_id': 'broken'}})
    assert invalid.value.status_code == 400
    assert form_id(' TO-1 ') == 'to-1'


def test_hash_ignores_transport_metadata_but_retains_files_and_measured_values():
    data = {'value': 9.1, 'timestamp': 'reading-time'}
    first = {'data': data, 'assignment_id': 'task', 'client_revision': 'a'}
    second = {'timestamp': 'new-clock', 'assignment_id': 'task', 'data': dict(reversed(list(data.items())))}
    files = {'photos/doc.pdf': 'checksum'}
    original = receipt_id('owner', first, files)
    assert receipt_id('owner', second, files) == original
    assert receipt_id('owner', second, {'photos/doc.pdf': 'new'}) != original
    assert receipt_id('other', second, files) != original
    for change in ({'data': {**data, 'value': 9.2}}, {'data': {**data, 'timestamp': 'later'}},
                   {'status': 'SIGNED'}, {'assignment_id': 'other'}, {'source_revision': 'other'}):
        assert receipt_id('owner', {**first, **change}, files) != original
