import { beforeEach, describe, expect, it, vi } from 'vitest';
import { fireEvent, screen, waitFor } from '@testing-library/react';
import type { Task } from '@/api/types';
import TransitionPanel from '@/features/status/TransitionPanel';
import { renderApp } from './render';
import '@testing-library/jest-dom/vitest';

const mocks = vi.hoisted(() => ({
  transitionTask: vi.fn(),
  addFeedback: vi.fn(),
}));
vi.mock('@/api/tasks', () => ({ transitionTask: mocks.transitionTask }));
vi.mock('@/api/feedback', () => ({ addFeedback: mocks.addFeedback }));
// Crepe 编辑器在 jsdom 里起不来，换成普通 textarea
vi.mock('@/components/markdown/MarkdownEditor', () => ({
  default: ({ onChange, placeholder }: { onChange: (v: string) => void; placeholder?: string }) => (
    <textarea aria-label="原因" placeholder={placeholder} onChange={(e) => onChange(e.target.value)} />
  ),
}));
const toast = vi.hoisted(() => Object.assign(vi.fn(), { success: vi.fn(), error: vi.fn(), warning: vi.fn(), info: vi.fn() }));
vi.mock('sonner', () => ({ toast }));

const task = (over: Partial<Task> = {}): Task => ({
  id: 'BOS-3', project_key: 'BOS', seq: 3, title: 't', status: 'DONE', priority: 'medium', labels: [],
  created_by: 'david', created_by_kind: 'human', assignee: 'keel', assignee_kind: 'agent',
  commits: [], kind: 'task', epic: null, milestone: null, milestone_name: null, progress: null, blocked: false,
  feedback_count: 0, open_question: false, created_at: '', updated_at: '',
  description: '', history: [], feedback: [], links: [], milestone_log: [], ...over,
});

describe('TransitionPanel', () => {
  beforeEach(() => { vi.clearAllMocks(); });

  it('原因随迁移一次提交（同一事务），不再先单独写 Feedback', async () => {
    const onChanged = vi.fn();
    const onClose = vi.fn();
    mocks.transitionTask.mockResolvedValue(task({ status: 'IN_PROGRESS' }));
    renderApp(<TransitionPanel task={task()} to="IN_PROGRESS" onClose={onClose} onChanged={onChanged} />);
    fireEvent.change(await screen.findByLabelText('原因'), { target: { value: '按钮没恢复' } });
    fireEvent.click(screen.getAllByRole('button').filter((b) => b.textContent === '打回')[0]);
    await waitFor(() => expect(onClose).toHaveBeenCalled());
    expect(mocks.transitionTask).toHaveBeenCalledTimes(1);
    expect(mocks.transitionTask).toHaveBeenCalledWith('BOS-3', 'IN_PROGRESS', {
      comment: undefined,
      feedback: { content: '按钮没恢复', kind: 'review' },
    });
    expect(mocks.addFeedback).not.toHaveBeenCalled();
    expect(onChanged).toHaveBeenCalled();
  });

  it('撤销用 comment 类反馈；迁移失败时不关面板、也没有单独写反馈（重试不会重复）', async () => {
    const onClose = vi.fn();
    mocks.transitionTask.mockRejectedValue(new Error('boom'));
    renderApp(<TransitionPanel task={task({ status: 'NEW' })} to="CANCELLED" onClose={onClose} />);
    fireEvent.change(await screen.findByLabelText('原因'), { target: { value: '被 BOS-9 覆盖' } });
    fireEvent.change(screen.getByLabelText('历史备注（可选）'), { target: { value: 'dup' } });
    const submit = screen.getAllByRole('button').filter((b) => b.textContent === '撤销')[0];
    fireEvent.click(submit);
    await waitFor(() => expect(mocks.transitionTask).toHaveBeenCalledTimes(1));
    expect(mocks.transitionTask).toHaveBeenCalledWith('BOS-3', 'CANCELLED', {
      comment: 'dup',
      feedback: { content: '被 BOS-9 覆盖', kind: 'comment' },
    });
    fireEvent.click(submit);
    await waitFor(() => expect(mocks.transitionTask).toHaveBeenCalledTimes(2));
    expect(mocks.addFeedback).not.toHaveBeenCalled();
    expect(onClose).not.toHaveBeenCalled();
  });
});
