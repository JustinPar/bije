import { describe, expect, it } from 'vitest'
import { fittedSize, squareCrop } from './image'

describe('fittedSize', () => {
  it('keeps small images and shrinks large ones to 2048 px on the long side', () => {
    expect(fittedSize(800, 600)).toEqual({ width: 800, height: 600 })
    expect(fittedSize(4032, 3024)).toEqual({ width: 2048, height: 1536 })
    expect(fittedSize(1000, 5000)).toEqual({ width: 410, height: 2048 })
  })
})

describe('squareCrop (the server’s icon: square, 512 px at most)', () => {
  it('takes the centred square of the short side, shrunk to 512 px', () => {
    expect(squareCrop(4032, 3024)).toEqual({ x: 504, y: 0, side: 3024, size: 512 })
    expect(squareCrop(1000, 3000)).toEqual({ x: 0, y: 1000, side: 1000, size: 512 })
  })
  it('keeps a small image’s size', () => {
    expect(squareCrop(300, 200)).toEqual({ x: 50, y: 0, side: 200, size: 200 })
  })
})
