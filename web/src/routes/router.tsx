import type { ComponentType } from 'react';
import { createBrowserRouter, Navigate } from 'react-router';
import AuthGate from '@/components/AuthGate';
import MainLayout from '@/layouts/MainLayout';

// 页面按路由懒加载：首屏只拉登录闸门 + 布局，各页（CodeMirror、看板、图表等）进入时再取
const page = (load: () => Promise<{ default: ComponentType }>) => async () => ({ Component: (await load()).default });

const router = createBrowserRouter([
  { path: '/login', lazy: page(() => import('@/pages/LoginPage')) },
  { path: '/register', lazy: page(() => import('@/pages/RegisterPage')) },
  {
    // 其余全部要登录
    element: <AuthGate />,
    children: [
      {
        path: '/',
        element: <MainLayout />,
        children: [
          { index: true, element: <Navigate to="/projects" replace /> },
          { path: 'projects', lazy: page(() => import('@/pages/ProjectsPage')) },
          { path: 'projects/:key', lazy: page(() => import('@/pages/ProjectTasksPage')) },
          { path: 'projects/:key/milestones', lazy: page(() => import('@/pages/MilestonesPage')) },
          { path: 'tasks/:id', lazy: page(() => import('@/pages/TaskDetailPage')) },
          { path: 'query', lazy: page(() => import('@/pages/QueryPage')) },
          { path: 'data', lazy: page(() => import('@/pages/DataPage')) },
          { path: 'account', lazy: page(() => import('@/pages/AccountPage')) },
          { path: 'org', lazy: page(() => import('@/pages/OrgPage')) },
          { path: '*', lazy: page(() => import('@/pages/NotFoundPage')) },
        ],
      },
    ],
  },
]);

export default router;
