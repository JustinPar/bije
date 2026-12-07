import { describe, expect, it } from 'vitest'
import { fittedSize } from './image'

describe('fittedSize', () => {
  it('keeps small images and shrinks large ones to 2048 px on the long side', () => {
    expect(fittedSize(800, 600)).toEqual({ width: 800, height: 600 })
    expect(fittedSize(4032, 3024)).toEqual({ width: 2048, height: 1536 })
    expect(fittedSize(1000, 5000)).toEqual({ width: 410, height: 2048 })
  })
})
