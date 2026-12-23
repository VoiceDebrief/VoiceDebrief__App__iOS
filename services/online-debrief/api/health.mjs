import { limits } from '../src/limits.mjs';
export default (req, res) => {
  res.setHeader('Content-Type', 'application/json');
  res.end(JSON.stringify({ ok: true, enabled: limits().enabled }));
};
