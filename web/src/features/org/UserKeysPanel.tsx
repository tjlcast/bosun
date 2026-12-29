import { useState } from 'react';
import { Ban, KeyRound } from 'lucide-react';
import { revokeAllUserKeys, revokeUserKey, useUserKeys, type ApiKey, type User } from '@/api/auth';
import ConfirmDialog from '@/components/ConfirmDialog';
import RelativeTime from '@/components/RelativeTime';
import SidePanel from '@/components/SidePanel';
import { useSnackbar } from '@/components/notify';
import { useApiError } from '@/components/useApiError';
import { keyStatusLabel } from '@/features/account/keyStatus';
import { Badge } from '@/components/ui/badge';
import { Button } from '@/components/ui/button';
import { Table, TableBody, TableCell, TableHead, TableHeader, TableRow } from '@/components/ui/table';
import { cn } from '@/lib/utils';

const SCOPE_LABEL: Record<string, string> = { read: '只读', write: '读写', manage: '管理' };

interface Props {
  user: User;
  onClose: () => void;
}

/**
 * 管理员查看 / 吊销成员的 API key（MCP / REST 的 Bearer）。看不到秘密值，只有前缀与权限；
 * 吊销是终态（主人不能轮换、不能恢复），用这把 key 建立的 MCP 会话立刻断开。
 * 停用用户也会让 key 全部失效，但再启用时没吊销的 key 会恢复——离职 / 设备丢失要在这里吊销。
 */
const UserKeysPanel = ({ user, onClose }: Props) => {
  const { data, isLoading } = useUserKeys(user.id);
  const [revoking, setRevoking] = useState<ApiKey | 'all' | null>(null);
  const [busy, setBusy] = useState(false);
  const { enqueueSnackbar } = useSnackbar();
  const handleError = useApiError();
  const keys = data?.keys ?? [];
  const active = keys.filter((k) => k.status === 'active');
  const single = revoking !== null && revoking !== 'all' ? revoking : null;

  const doRevoke = async () => {
    if (!revoking) return;
    setBusy(true);
    try {
      if (revoking === 'all') {
        const done = await revokeAllUserKeys(user.id);
        enqueueSnackbar(done.length ? `已吊销 ${done.length} 把 key` : '没有需要吊销的 key', { variant: 'success' });
      } else {
        await revokeUserKey(user.id, revoking.id);
        enqueueSnackbar(`已吊销「${revoking.name}」`, { variant: 'success' });
      }
      setRevoking(null);
    } catch (e) { handleError(e); } finally { setBusy(false); }
  };

  return (
    <SidePanel
      title={`${user.name} 的 API Key`}
      size="lg"
      onClose={onClose}
      busy={busy}
      actions={
        <Button variant="destructive" disabled={busy || active.length === 0} onClick={() => setRevoking('all')}>
          <Ban />吊销全部有效 key（{active.length}）
        </Button>
      }
    >
      <p className="mb-4 text-sm text-muted-foreground">
        {user.email} · 吊销后对方的 Agent 立刻收到 401、已连的 MCP 会话断开，且不可恢复；对方在账户页会看到「管理员已吊销」。
      </p>
      {isLoading ? (
        <div className="py-10 text-center text-sm text-muted-foreground">加载中…</div>
      ) : keys.length === 0 ? (
        <div className="flex flex-col items-center gap-2 py-10 text-center text-sm text-muted-foreground">
          <KeyRound className="size-6" />这个用户还没有建过 key
        </div>
      ) : (
        <Table>
          <TableHeader className="bg-muted/40">
            <TableRow className="hover:bg-transparent">
              <TableHead>名字</TableHead>
              <TableHead>权限</TableHead>
              <TableHead>创建</TableHead>
              <TableHead>最近使用</TableHead>
              <TableHead>状态</TableHead>
              <TableHead className="w-20" />
            </TableRow>
          </TableHeader>
          <TableBody>
            {keys.map((k) => (
              <TableRow key={k.id} className={k.status !== 'active' ? 'opacity-55' : undefined}>
                <TableCell>
                  <div className="font-medium">{k.name}</div>
                  <code className="text-xs text-muted-foreground">{k.prefix}…</code>
                </TableCell>
                <TableCell>
                  <div className="flex max-w-56 flex-wrap gap-1">
                    {(k.scopes ?? ['*']).map((s) => (
                      <Badge key={s} variant="outline" className="font-normal">{s === '*' ? 'legacy 全量' : SCOPE_LABEL[s] ?? s}</Badge>
                    ))}
                    <Badge variant="secondary" className="font-normal">{k.project_keys?.length ? k.project_keys.join(', ') : '全部项目'}</Badge>
                  </div>
                </TableCell>
                <TableCell><RelativeTime value={k.created_at} /></TableCell>
                <TableCell>{k.last_used_at ? <RelativeTime value={k.last_used_at} /> : <span className="text-xs text-muted-foreground">从未</span>}</TableCell>
                <TableCell>
                  <span className="inline-flex items-center gap-1.5 text-sm">
                    <span className={cn('size-2 rounded-full', k.status === 'active' ? 'bg-emerald-500' : 'bg-muted-foreground/50')} />
                    {keyStatusLabel(k)}
                  </span>
                </TableCell>
                <TableCell className="text-right">
                  {k.status === 'active' && (
                    <Button size="sm" variant="ghost" className="text-destructive" disabled={busy} onClick={() => setRevoking(k)}>吊销</Button>
                  )}
                </TableCell>
              </TableRow>
            ))}
          </TableBody>
        </Table>
      )}
      <ConfirmDialog
        open={!!revoking}
        title={single ? `吊销「${single.name}」？` : `吊销 ${user.name} 的全部有效 key？`}
        message={single
          ? <>用它的 Agent 立刻收到 401、MCP 会话断开，且不可恢复。<br /><code>{single.prefix}…</code></>
          : <>共 {active.length} 把。用它们的 Agent 立刻收到 401、MCP 会话断开，且不可恢复。</>}
        confirmText="吊销"
        danger
        busy={busy}
        onConfirm={doRevoke}
        onClose={() => setRevoking(null)}
      />
    </SidePanel>
  );
};

export default UserKeysPanel;
