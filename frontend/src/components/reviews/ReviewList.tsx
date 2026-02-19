import { Star } from 'lucide-react';
import { formatDistanceToNow } from 'date-fns';
import type { Review } from '../../backend';
import EmptyState from '../common/EmptyState';

interface ReviewListProps {
  reviews: Review[];
}

export default function ReviewList({ reviews }: ReviewListProps) {
  if (reviews.length === 0) {
    return <EmptyState title="No reviews yet" description="Be the first to leave a review" />;
  }

  return (
    <div className="space-y-4">
      {reviews.map((review) => (
        <div key={review.id} className="border-b pb-4 last:border-0">
          <div className="flex items-center gap-2 mb-2">
            <div className="flex">
              {Array.from({ length: 5 }).map((_, i) => (
                <Star
                  key={i}
                  className={`h-4 w-4 ${
                    i < Number(review.rating) ? 'fill-yellow-400 text-yellow-400' : 'text-gray-300'
                  }`}
                />
              ))}
            </div>
            <span className="text-sm text-muted-foreground">
              {formatDistanceToNow(new Date(Number(review.timestamp) / 1000000), { addSuffix: true })}
            </span>
          </div>
          {review.comment && <p className="text-sm">{review.comment}</p>}
        </div>
      ))}
    </div>
  );
}
