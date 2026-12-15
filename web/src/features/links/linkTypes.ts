import type { LinkType, TaskLink } from '@/api/types';

export const LINK_TYPE_LABEL: Record<LinkType, string> = { depends_on: '依赖', replaces: '替代' };

/** 依赖出链是否还挡着本任务：以服务端的 blocking 为准（依赖跟随替代者）；老数据没有这个字段时按对端状态推 */
export const isBlocking = (l: TaskLink) =>
  l.type === 'depends_on' && l.direction === 'out'
  && (l.blocking ?? (l.status !== 'DONE' && l.status !== 'VERIFIED'));

/** 实际要等的任务：对端被替代了就是替代者，否则是对端本身 */
export const waitingOn = (l: TaskLink) => (l.replaced_by?.length ? l.replaced_by : [l.task]);

/** 挡着本任务的实际任务 id（去重） */
export const blockerIds = (links: readonly TaskLink[] | undefined) =>
  [...new Set((links ?? []).filter(isBlocking).flatMap(waitingOn))];
