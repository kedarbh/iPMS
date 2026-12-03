'use client';

import React, { useState, useEffect, useCallback, useRef } from 'react';
import { createPortal } from 'react-dom';
import { tourFor, tourSeenKey, type TourStep } from './product-tour-steps';

/** The visible element a step points at, or null when none of its selectors match one on this page. */
function findTarget(step: TourStep): Element | null {
  if (!step.selector) return null;
  for (const sel of step.selector.split(',').map((s) => s.trim())) {
    const el = document.querySelector(sel);
    if (!el) continue;
    const rect = el.getBoundingClientRect();
    if (rect.width > 0 && rect.height > 0) return el;
  }
  return null;
}

/** The role's steps that have something to point at here; centred steps always stay. */
function stepsOnScreen(steps: readonly TourStep[]): TourStep[] {
  return steps.filter((step) => !step.selector || findTarget(step) !== null);
}

/**
 * The first-visit tour. The Sidebar renders it with the signed-in person's
 * home, worked out on the server from their roles, so the tour never guesses
 * the role from the page it happens to open on.
 */
export function ProductTour({ home }: { home: string }) {
  const tour = tourFor(home);
  const [mounted, setMounted] = useState(false);
  const [isActive, setIsActive] = useState(false);
  const [steps, setSteps] = useState<TourStep[]>([]);
  const [currentStepIndex, setCurrentStepIndex] = useState(0);
  const [targetRect, setTargetRect] = useState<DOMRect | null>(null);
  const [popoverPos, setPopoverPos] = useState<{
    top: number;
    left: number;
    arrowPlacement: 'top' | 'bottom' | 'left' | 'right' | 'none';
    arrowOffset: number;
  }>({
    top: 0,
    left: 0,
    arrowPlacement: 'bottom',
    arrowOffset: 32,
  });

  const popoverRef = useRef<HTMLDivElement>(null);

  useEffect(() => {
    setMounted(true);
  }, []);

  const start = useCallback(() => {
    setSteps(stepsOnScreen(tour.steps));
    setCurrentStepIndex(0);
    setIsActive(true);
  }, [tour]);

  // Starts once per home, on the first signed-in page after the tour changed.
  useEffect(() => {
    if (!mounted) return;
    try {
      if (localStorage.getItem(tourSeenKey(home))) return;
    } catch {
      // Storage blocked (private mode): show it; closing it just will not stick.
    }
    const timer = setTimeout(start, 500);
    return () => clearTimeout(timer);
  }, [mounted, home, start]);

  // Anything on the page can replay it.
  useEffect(() => {
    window.addEventListener('ipms:start-product-tour', start);
    return () => window.removeEventListener('ipms:start-product-tour', start);
  }, [start]);

  const closeTour = useCallback(() => {
    try {
      localStorage.setItem(tourSeenKey(home), 'true');
    } catch {
      // Ignore
    }
    setIsActive(false);
  }, [home]);

  // When step changes, scroll target element into view smoothly once
  useEffect(() => {
    if (!isActive) return;
    const step = steps[currentStepIndex];
    if (!step) return;

    findTarget(step)?.scrollIntoView({ behavior: 'smooth', block: 'nearest' });
  }, [isActive, currentStepIndex, steps]);

  // Calculate target position and popover layout dynamically
  const updateTargetPosition = useCallback(() => {
    if (!isActive) return;

    const step = steps[currentStepIndex];
    if (!step) return;

    const targetEl = findTarget(step);

    const popoverWidth = 330;
    const popoverHeight = popoverRef.current?.offsetHeight ?? 180;
    const viewportWidth = window.innerWidth;
    const viewportHeight = window.innerHeight;

    if (!targetEl) {
      setTargetRect(null);
      // Cleanly center the popover on screen when no element is present, without an arrow
      const top = Math.max(16, (viewportHeight - popoverHeight) / 2);
      const left = Math.max(16, (viewportWidth - popoverWidth) / 2);
      setPopoverPos({ top, left, arrowPlacement: 'none', arrowOffset: 0 });
      return;
    }

    const rect = targetEl.getBoundingClientRect();
    setTargetRect(rect);

    // Compute popover position relative to target
    const padding = 14;
    let top = rect.bottom + padding;
    let left = rect.left + rect.width / 2 - popoverWidth / 2;
    let arrowPlacement: 'top' | 'bottom' | 'left' | 'right' = 'top';

    const preferred = step.placement ?? 'bottom';

    if (preferred === 'right') {
      if (rect.right + popoverWidth + padding < viewportWidth) {
        top = rect.top + rect.height / 2 - popoverHeight / 2;
        left = rect.right + padding;
        arrowPlacement = 'left';
      } else {
        top = rect.bottom + padding;
        left = rect.left + rect.width / 2 - popoverWidth / 2;
        arrowPlacement = 'top';
      }
    } else if (preferred === 'left') {
      if (rect.left - popoverWidth - padding > 0) {
        top = rect.top + rect.height / 2 - popoverHeight / 2;
        left = rect.left - popoverWidth - padding;
        arrowPlacement = 'right';
      } else {
        top = rect.bottom + padding;
        left = rect.left + rect.width / 2 - popoverWidth / 2;
        arrowPlacement = 'top';
      }
    } else if (preferred === 'top') {
      if (rect.top - popoverHeight - padding > 10) {
        top = rect.top - popoverHeight - padding;
        arrowPlacement = 'bottom';
      } else {
        top = rect.bottom + padding;
        arrowPlacement = 'top';
      }
    } else {
      // Preferred 'bottom'
      if (top + popoverHeight > viewportHeight - 10) {
        if (rect.top - popoverHeight - padding > 10) {
          top = rect.top - popoverHeight - padding;
          arrowPlacement = 'bottom';
        }
      }
    }

    // Viewport edge clamping
    left = Math.max(16, Math.min(viewportWidth - popoverWidth - 16, left));
    top = Math.max(16, Math.min(viewportHeight - popoverHeight - 16, top));

    // Dynamic caret arrow position pointing accurately at target's center
    let arrowOffset = 32;
    if (arrowPlacement === 'top' || arrowPlacement === 'bottom') {
      const targetCenterX = rect.left + rect.width / 2;
      arrowOffset = Math.max(22, Math.min(popoverWidth - 22, targetCenterX - left));
    } else {
      const targetCenterY = rect.top + rect.height / 2;
      arrowOffset = Math.max(20, Math.min(popoverHeight - 20, targetCenterY - top));
    }

    setPopoverPos({ top, left, arrowPlacement, arrowOffset });
  }, [isActive, currentStepIndex, steps]);

  // Keep target position in sync on resize and scroll at 60fps
  useEffect(() => {
    if (!isActive) return;

    updateTargetPosition();

    let rafId: number | null = null;
    const handleScrollOrResize = () => {
      if (rafId !== null) cancelAnimationFrame(rafId);
      rafId = requestAnimationFrame(() => {
        updateTargetPosition();
      });
    };

    window.addEventListener('resize', handleScrollOrResize);
    window.addEventListener('scroll', handleScrollOrResize, true);

    return () => {
      if (rafId !== null) cancelAnimationFrame(rafId);
      window.removeEventListener('resize', handleScrollOrResize);
      window.removeEventListener('scroll', handleScrollOrResize, true);
    };
  }, [isActive, updateTargetPosition]);

  // Keyboard navigation
  useEffect(() => {
    if (!isActive) return;

    const handleKeyDown = (e: KeyboardEvent) => {
      if (e.key === 'Escape') {
        closeTour();
      } else if (e.key === 'ArrowRight') {
        if (currentStepIndex < steps.length - 1) {
          setCurrentStepIndex((prev) => prev + 1);
        } else {
          closeTour();
        }
      } else if (e.key === 'ArrowLeft') {
        if (currentStepIndex > 0) {
          setCurrentStepIndex((prev) => prev - 1);
        }
      }
    };

    window.addEventListener('keydown', handleKeyDown);
    return () => window.removeEventListener('keydown', handleKeyDown);
  }, [isActive, currentStepIndex, steps.length, closeTour]);

  if (!mounted || !isActive || steps.length === 0) return null;

  const currentStep = steps[currentStepIndex] ?? steps[0]!;
  const isFirst = currentStepIndex === 0;
  const isLast = currentStepIndex === steps.length - 1;

  // Mask calculations (spotlight cutout)
  const spotlightPad = 6;
  const spotX = targetRect ? Math.max(0, targetRect.left - spotlightPad) : 0;
  const spotY = targetRect ? Math.max(0, targetRect.top - spotlightPad) : 0;
  const spotW = targetRect ? targetRect.width + spotlightPad * 2 : 0;
  const spotH = targetRect ? targetRect.height + spotlightPad * 2 : 0;

  const overlayContent = (
    <aside className="product-tour-overlay" aria-label={`${tour.label} tour`} role="dialog" aria-modal="true">
      {/* SVG Spotlight Cutout Backdrop */}
      <svg className="product-tour-svg-backdrop" width="100%" height="100%">
        <defs>
          <mask id="tour-spotlight-mask">
            {/* White covers entire screen */}
            <rect x="0" y="0" width="100%" height="100%" fill="white" />
            {/* Black cutout reveals target element ONLY when target exists */}
            {targetRect && (
              <rect
                className="tour-mask-cutout"
                x={spotX}
                y={spotY}
                width={spotW}
                height={spotH}
                rx="12"
                ry="12"
                fill="black"
              />
            )}
          </mask>
        </defs>
        {/* Shaded backdrop masked with transparent cutout */}
        <rect
          x="0"
          y="0"
          width="100%"
          height="100%"
          fill="rgba(15, 23, 42, 0.70)"
          mask="url(#tour-spotlight-mask)"
        />
      </svg>

      {/* Animated Pulsing Spotlight Ring around Target Element */}
      {targetRect && (
        <div
          className="tour-spotlight-halo"
          style={{
            top: `${spotY}px`,
            left: `${spotX}px`,
            width: `${spotW}px`,
            height: `${spotH}px`,
          }}
          aria-hidden="true"
        />
      )}

      {/* Floating Contextual Tooltip Popover (Matches Guided Tour Reference) */}
      <div
        ref={popoverRef}
        className={`tour-popover-card arrow-${popoverPos.arrowPlacement}`}
        style={
          {
            top: `${popoverPos.top}px`,
            left: `${popoverPos.left}px`,
            '--arrow-offset': `${popoverPos.arrowOffset}px`,
          } as React.CSSProperties
        }
      >
        <header className="tour-popover-header">
          <div>
            <p className="tour-popover-eyebrow">{tour.label}</p>
            <h3 className="tour-popover-title">{currentStep.title}</h3>
          </div>
          <button
            type="button"
            className="tour-close-btn"
            onClick={closeTour}
            aria-label="Close tour"
            title="Close (Esc)"
          >
            <svg width="10" height="10" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2.8" strokeLinecap="round" strokeLinejoin="round">
              <line x1="18" y1="6" x2="6" y2="18" />
              <line x1="6" y1="6" x2="18" y2="18" />
            </svg>
          </button>
        </header>

        <p className="tour-popover-content">{currentStep.content}</p>

        <footer className="tour-popover-footer">
          <button
            type="button"
            className="tour-secondary-btn"
            onClick={isFirst ? closeTour : () => setCurrentStepIndex((prev) => prev - 1)}
          >
            {isFirst ? 'Skip tour' : 'Back'}
          </button>

          <span className="tour-step-counter">
            {currentStepIndex + 1} of {steps.length}
          </span>

          <button
            type="button"
            className="tour-primary-btn"
            onClick={() => {
              if (isLast) {
                closeTour();
              } else {
                setCurrentStepIndex((prev) => prev + 1);
              }
            }}
          >
            {isLast ? 'Done' : 'Next'}
          </button>
        </footer>
      </div>
    </aside>
  );

  return createPortal(overlayContent, document.body);
}
