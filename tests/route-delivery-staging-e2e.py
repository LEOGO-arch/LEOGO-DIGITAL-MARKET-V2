"""Real JWT/RPC staging journeys. No service key; no production endpoint accepted.

Create an isolated cohort with fixtures/route-delivery-staging-setup.sql first.
The ignored fixture file contains ephemeral passwords; never commit it or tokens.
Run: python tests/route-delivery-staging-e2e.py --fixture-file .artifacts/qa418-fixture.json
The checkpoint permits safe resume after a failure without duplicate orders/payouts.
No payment provider is called: these are simulated manual payment proofs on staging.
"""
import argparse
import base64
import datetime
import json
import os
from pathlib import Path
import time
from urllib.error import HTTPError
from urllib.request import Request, urlopen

STAGING = 'https://uxikemfrzqatsbqutida.supabase.co'


class Journey:
    def __init__(self, fixture_file):
        self.fixture = json.loads(Path(fixture_file).read_text())
        assert self.fixture['url'] == STAGING, 'Production or unknown endpoint prohibited'
        assert self.fixture['project_ref'] == 'uxikemfrzqatsbqutida'
        assert self.fixture['run'].startswith('QA418-')
        self.root = Path(fixture_file).parent
        self.path = self.root / (self.fixture['run'] + '-results.json')
        self.state = json.loads(self.path.read_text()) if self.path.exists() else {
            'run': self.fixture['run'], 'endpoint': STAGING, 'completed': {}, 'failures': []}
        self.tokens = {}

    def request(self, path, role=None, body=None, method='POST', content_type='application/json'):
        headers = {'apikey': self.fixture['api_key'], 'Content-Type': content_type}
        if role:
            headers['Authorization'] = 'Bearer ' + self.tokens[role]
        data = body if isinstance(body, bytes) else json.dumps(body).encode() if body is not None else None
        req = Request(STAGING + path, data=data, headers=headers, method=method)
        with urlopen(req, timeout=30) as response:
            raw = response.read()
            return json.loads(raw) if raw else None

    def rpc(self, role, name, args):
        return self.request('/rest/v1/rpc/' + name, role, args)

    def save(self):
        self.path.write_text(json.dumps(self.state, indent=2))

    def step(self, name, fn):
        if name in self.state['completed']:
            return self.state['completed'][name]['result']
        started = time.monotonic()
        try:
            result = fn()
            self.state['completed'][name] = {'result': result, 'seconds': round(time.monotonic()-started, 3),
                'at': datetime.datetime.now(datetime.timezone.utc).isoformat()}
            self.save()
            print('PASS ' + name, flush=True)
            return result
        except Exception as error:
            message = error.read().decode() if isinstance(error, HTTPError) else str(error)
            self.state['failures'].append({'step': name, 'message': message})
            self.save()
            raise RuntimeError(name + ': ' + message) from None

    def denied(self, role, name, args, text):
        try:
            self.rpc(role, name, args)
        except HTTPError as error:
            message = error.read().decode()
            assert error.code >= 400 and text.lower() in message.lower(), message
            return {'rejected': True, 'reason': text}
        raise AssertionError('Unauthorized/invalid operation was accepted')

    def check(self, condition, message):
        assert condition, message
        return {'verified': message}

    def signin(self):
        for role, user in self.fixture['roles'].items():
            session = self.request('/auth/v1/token?grant_type=password', body={
                'email': user['email'], 'password': self.fixture['password']})
            self.tokens[role] = session['access_token']
            profile = self.request('/auth/v1/user', role, method='GET')
            assert profile['id'] == user['id']
        self.step('eight isolated identities authenticate with real JWTs', lambda: {'count': len(self.tokens)})

    def detail(self, order_id):
        return self.rpc('admin', 'admin_get_marketplace_order_detail', {'p_order_id': order_id})

    def flow(self, zone):
        f = self.fixture
        prefix = zone + ': '
        items = [{'product_id': f['product_id'], 'quantity': 1}]
        quote_args = {'p_items': items, 'p_delivery_zone': zone, 'p_county': 'Nairobi',
            'p_sub_county': 'Westlands', 'p_estate': f['run']+' Estate',
            'p_pickup_station_id': f['pickup_station_id'] if zone == 'pickup' else None, 'p_location_link': None}
        quote = self.step(prefix+'server checkout quote', lambda: self.rpc('customer', 'customer_market_day_checkout_quote', quote_args))
        created = self.step(prefix+'customer creates order with payment proof', lambda: self.rpc('customer', 'customer_create_marketplace_order_v2', {
            **{k: v for k, v in quote_args.items() if k != 'p_location_link'},
            'p_receiver_name': f['run']+' Customer', 'p_contact_number': '0700000419',
            'p_landmark': 'Isolated staging fixture', 'p_location_link': None,
            'p_payment_method': 'till', 'p_payment_message': f['run']+'-SIMULATED-NO-REAL-MONEY', 'p_use_reward_points': False}))
        order_id = created['order_id']
        self.step(prefix+'quote equals authoritative order total', lambda: self.check(
            float(quote['grand_total_kes']) == float(created['grand_total_kes']), 'quoted and created totals match'))
        detail = self.step(prefix+'admin loads created order', lambda: self.detail(order_id))
        seller_order = next(s for s in detail['sellers'] if s['seller_id'] == f['roles']['seller']['id'])
        so_id = seller_order.get('seller_order_id') or seller_order['id']
        self.step(prefix+'customer cannot verify payment', lambda: self.denied('customer', 'admin_verify_marketplace_order_payment',
            {'p_order_id': order_id, 'p_paid': True, 'p_notes': 'Payment notification reference: QA418TEST'}, 'permission'))
        self.step(prefix+'unrelated customer cannot view pricing snapshot', lambda: self.denied('outsider', 'order_delivery_pricing_snapshot',
            {'p_order_id': order_id}, 'access'))
        self.step(prefix+'settlement blocked before delivery', lambda: self.denied('seller', 'seller_request_settlement',
            {'p_account_id': f['settlement_account_id'], 'p_amount_kes': 100, 'p_note': f['run']}, 'available balance'))
        self.step(prefix+'payment evidence required', lambda: self.denied('admin', 'admin_verify_marketplace_order_payment',
            {'p_order_id': order_id, 'p_paid': True, 'p_notes': 'QA fixture without notification proof'}, 'notification'))
        self.step(prefix+'admin verifies simulated payment with evidence', lambda: self.rpc('admin', 'admin_verify_marketplace_order_payment',
            {'p_order_id': order_id, 'p_paid': True, 'p_notes': 'Payment notification reference: '+f['run']+'-'+zone+'\nStaging simulation only; no real transfer.'}))
        for status in ['received', 'packed_ready']:
            self.step(prefix+'seller '+status, lambda status=status: self.rpc('seller', 'seller_update_order_status', {'p_seller_order_id': so_id, 'p_status': status}))
        parcel = self.step(prefix+'seller books parcel into sorting center', lambda: self.rpc('seller', 'seller_book_order_to_sorting_center',
            {'p_seller_order_id': so_id, 'p_center_id': f['origin_center_id'], 'p_weight_kg': 1.5}))
        parcel_id = parcel['parcel_id']
        self.step(prefix+'seller confirms physical handover', lambda: self.rpc('seller', 'seller_confirm_sorting_center_handover',
            {'p_parcel_id': parcel_id, 'p_remarks': f['run']}))
        self.step(prefix+'sorting receives physical parcel', lambda: self.rpc('sorter_a', 'sorting_staff_record_parcel',
            {'p_parcel_id': parcel_id, 'p_action': 'receive', 'p_remarks': f['run']}))
        self.step(prefix+'sorting routes parcel to destination center', lambda: self.rpc('sorter_a', 'sorting_staff_record_parcel',
            {'p_parcel_id': parcel_id, 'p_action': 'sort', 'p_destination_center_id': f['destination_center_id'], 'p_remarks': f['run']}))
        shipment = self.step(prefix+'sorting prepares manifest', lambda: self.rpc('sorter_a', 'sorting_staff_create_shipment', {
            'p_origin_center_id': f['origin_center_id'], 'p_destination_center_id': f['destination_center_id'], 'p_parcel_ids': [parcel_id]}))
        shipment_id = shipment['shipment_id']
        self.step(prefix+'same preparer cannot verify manifest', lambda: self.denied('sorter_a', 'sorting_staff_update_shipment',
            {'p_shipment_id': shipment_id, 'p_action': 'verify'}, 'different staff'))
        self.step(prefix+'second staff verifies manifest', lambda: self.rpc('sorter_b', 'sorting_staff_update_shipment', {'p_shipment_id': shipment_id, 'p_action': 'verify'}))
        self.step(prefix+'origin dispatches shipment', lambda: self.rpc('sorter_a', 'sorting_staff_update_shipment', {'p_shipment_id': shipment_id, 'p_action': 'dispatch', 'p_remarks': f['run']}))
        self.step(prefix+'destination scans parcel receipt', lambda: self.rpc('sorter_b', 'sorting_staff_update_shipment',
            {'p_shipment_id': shipment_id, 'p_action': 'receive', 'p_received_parcel_ids': [parcel_id], 'p_damaged_parcel_ids': [], 'p_remarks': f['run']}))
        self.step(prefix+'sorting releases last-mile parcel', lambda: self.rpc('sorter_b', 'sorting_staff_record_parcel',
            {'p_parcel_id': parcel_id, 'p_action': 'mark_ready_for_last_mile', 'p_remarks': f['run']}))
        assigned = self.step(prefix+'admin assigns rider', lambda: self.rpc('admin', 'admin_assign_rider_to_order',
            {'p_order_id': order_id, 'p_rider_id': f['roles']['rider']['id']}))
        job_id = assigned['delivery_job_id']
        self.step(prefix+'rider collects from sorting center', lambda: self.rpc('rider', 'rider_update_delivery_status_v3',
            {'p_delivery_job_id': job_id, 'p_status': 'picked_up', 'p_note': f['run'], 'p_cod_payment_confirmed': False}))
        self.step(prefix+'rider starts final delivery', lambda: self.rpc('rider', 'rider_update_delivery_status_v3',
            {'p_delivery_job_id': job_id, 'p_status': 'on_the_way', 'p_note': f['run'], 'p_cod_payment_confirmed': False}))
        if zone == 'pickup':
            self.step(prefix+'rider cannot complete pickup order', lambda: self.denied('rider', 'rider_update_delivery_status_v3',
                {'p_delivery_job_id': job_id, 'p_status': 'delivered', 'p_cod_payment_confirmed': False}, 'Pickup Station Partner'))
            self.step(prefix+'rider delivers to pickup station', lambda: self.rpc('rider', 'rider_update_delivery_status_v3',
                {'p_delivery_job_id': job_id, 'p_status': 'delivered_to_pickup_station', 'p_note': f['run']}))
            photo = f['roles']['pickup']['id']+'/'+f['run']+'-proof.png'
            self.step(prefix+'pickup uploads actual fixture photo', lambda: self.request('/storage/v1/object/pickup-station-proof/'+photo, 'pickup',
                base64.b64decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+a1X8AAAAASUVORK5CYII='), content_type='image/png'))
            self.step(prefix+'station receives parcel with proof', lambda: self.rpc('pickup', 'pickup_partner_receive_parcel',
                {'p_code': created['order_reference'], 'p_receive_photo_path': photo, 'p_notes': f['run']}))
            self.step(prefix+'station verifies customer and hands over', lambda: self.rpc('pickup', 'pickup_partner_handover_parcel',
                {'p_code': created['order_reference'], 'p_handover_photo_path': photo, 'p_customer_id_number': 'QA41800001', 'p_notes': f['run']}))
        else:
            self.step(prefix+'rider confirms doorstep delivery', lambda: self.rpc('rider', 'rider_update_delivery_status_v3',
                {'p_delivery_job_id': job_id, 'p_status': 'delivered', 'p_note': f['run'], 'p_cod_payment_confirmed': False}))
        delivered = self.step(prefix+'admin verifies final delivery/payment state', lambda: self.detail(order_id))
        self.step(prefix+'order delivered and payment verified', lambda: self.check(
            delivered['order']['order_status']=='delivered' and delivered['order']['payment_status']=='verified_paid', 'delivered and verified_paid'))
        request_id = self.step(prefix+'seller requests earned settlement', lambda: self.rpc('seller', 'seller_request_settlement',
            {'p_account_id': f['settlement_account_id'], 'p_amount_kes': 100, 'p_note': f['run']+' simulated payout'}))
        self.step(prefix+'customer cannot approve seller payout', lambda: self.denied('customer', 'admin_pay_seller_settlement_request',
            {'p_request_id': request_id, 'p_reference': f['run']+'-DENY'}, 'permission'))
        self.step(prefix+'admin reviews settlement', lambda: self.rpc('admin', 'admin_review_seller_settlement_request',
            {'p_request_id': request_id, 'p_decision': 'under_review', 'p_notes': f['run']}))
        self.step(prefix+'admin records simulated seller settlement', lambda: self.rpc('admin', 'admin_pay_seller_settlement_request',
            {'p_request_id': request_id, 'p_reference': f['run']+'-'+zone+'-PAYOUT', 'p_notes': 'STAGING SIMULATION ONLY; no real payout'}))
        self.step(prefix+'same settlement cannot be paid twice', lambda: self.denied('admin', 'admin_pay_seller_settlement_request',
            {'p_request_id': request_id, 'p_reference': f['run']+'-DUP'}, 'already closed'))

    def run(self):
        self.signin()
        self.step('customer denied admin route management', lambda: self.denied('customer','admin_list_delivery_routes',{},'permission'))
        for zone in ['cbd', 'pickup']:
            self.flow(zone)
        self.state['status']='passed'
        self.save()
        print('Authenticated staging E2E passed: '+str(len(self.state['completed']))+' steps; '+self.fixture['run'])


if __name__ == '__main__':
    parser=argparse.ArgumentParser()
    parser.add_argument('--fixture-file', required=True)
    args=parser.parse_args()
    Journey(args.fixture_file).run()
