import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const read = (path) => readFileSync(new URL(path, import.meta.url), 'utf8').replaceAll('\r\n', '\n');
const schema = read('../supabase/schema.sql');
const patch = read('../supabase/patch-047-staff-admin-capabilities.sql');
const definition = (sql, name) => {
  const start = sql.indexOf(`create or replace function public.${name}(`);
  assert.ok(start >= 0, name);
  return sql.slice(start, sql.indexOf('$$;', start) + 3);
};

test('existing admin features share the approved staff check', () => {
  assert.match(definition(schema, 'is_admin'), /role in \('admin', 'manager'\)[\s\S]*status = 'approved'[\s\S]*not password_reset_required/);
  for (const name of ['create_room_blocks', 'cancel_booking', 'get_push_subscription_status', 'reset_rehearsal_tracking']) {
    const body = definition(patch, name);
    assert.equal(body, definition(schema, name));
    assert.match(body, /public\.is_admin\(auth\.uid\(\)\)/);
    assert.doesNotMatch(body, /public\.is_super_admin/);
  }
});

test('staff can delegate only the two lower roles, without raw profile write access', () => {
  for (const name of ['set_staff_role', 'protect_profile_role_update', 'protect_privileged_profile_update']) {
    assert.equal(definition(patch, name), definition(schema, name));
  }
  const role = definition(patch, 'set_staff_role');
  assert.match(role, /if not public\.is_admin\(auth\.uid\(\)\)/);
  assert.match(role, /p_role not in \('member', 'manager'\)/);
  assert.match(role, /set role = p_role\s+where id = p_profile_id and status = 'approved'\s+and role in \('member', 'manager'\)/);
  assert.match(role, /insert into public\.audit_logs/);
  assert.match(schema, /create policy "profiles_admin_update"[\s\S]*?using \(public\.is_super_admin\(auth\.uid\(\)\)\)/);
  assert.match(definition(patch, 'protect_profile_role_update'), /old\.role = 'admin' or new\.role = 'admin'/);
  assert.match(patch, /revoke all on function public\.set_staff_role\(uuid, text\) from public, anon/);
});
