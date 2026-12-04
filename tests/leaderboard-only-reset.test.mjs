import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const read = (path) => readFileSync(new URL(path, import.meta.url), 'utf8').replaceAll('\r\n', '\n');
const patch = read('../supabase/patch-046-leaderboard-only-reset.sql');
const schema = read('../supabase/schema.sql');
const functionBody = (sql, name) => {
  const start = sql.indexOf(`function public.${name}()`);
  assert.ok(start >= 0, name);
  return sql.slice(start, sql.indexOf('$$;', start) + 3);
};

test('team and personal totals ignore the leaderboard cutoff', () => {
  for (const name of ['get_team_rehearsal_totals', 'get_my_total_rehearsal_duration']) {
    const body = functionBody(patch, name);
    assert.equal(body, functionBody(schema, name));
    assert.doesNotMatch(body, /rehearsal_tracking_settings|count_from_date/);
    assert.match(body, /is_approved\(auth.uid\(\)\)/);
  }
  assert.match(functionBody(patch, 'get_my_total_rehearsal_duration'), /bas.user_id = auth.uid\(\)/);
  assert.match(functionBody(schema, 'get_rehearsal_leaderboard'), /booking_date >= tw.count_from_date/);
});

test('the migration does not reset anything and only exposes the existing guarded reset', () => {
  assert.doesNotMatch(patch, /\b(?:insert|update|delete|truncate)\s/i);
  assert.doesNotMatch(patch, /function public.get_my_rehearsal_recap/);
  assert.match(functionBody(patch, 'reset_rehearsal_leaderboard'), /security invoker[\s\S]*select public.reset_rehearsal_tracking\(\)/);
  assert.match(functionBody(schema, 'reset_rehearsal_tracking'), /is_admin\(auth.uid\(\)\)/);
});
