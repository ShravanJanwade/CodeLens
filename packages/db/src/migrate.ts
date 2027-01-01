// Entry point: pnpm --filter @codelens/db migrate
import { migrate } from './migrations';

migrate().catch((error) => {
  console.error(error);
  process.exitCode = 1;
});
